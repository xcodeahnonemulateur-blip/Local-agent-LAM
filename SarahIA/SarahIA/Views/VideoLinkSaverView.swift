import SwiftUI
import UniformTypeIdentifiers
import Foundation
import AVFoundation
import AVKit
@preconcurrency import Photos
import Darwin

/// Present after user action; the initial URL is never downloaded automatically.
@available(iOS 16.0, *)
@MainActor
struct VideoLinkSaverView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft: String
    @State private var route: VideoLinkRoute?
    @State private var staged: URL?
    @State private var player: AVPlayer?
    @State private var action: String?
    @State private var message: String?
    @State private var asking = false
    @State private var picking = false
    @State private var saved = false

    init(initialLink: String = "") {
        _draft = State(initialValue: initialLink)
        if initialLink.isEmpty { return }
        do { _route = State(initialValue: try VideoLinkPolicy.classify(initialLink)) }
        catch { _message = State(initialValue: error.localizedDescription) }
    }

    /// Syntactic only. No DNS, network, pasteboard reading, model or external service.
    nonisolated static func canReview(_ raw: String) -> Bool { (try? VideoLinkPolicy.classify(raw)) != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Lien ou fichier") {
                    TextField("Colle un lien HTTPS", text: $draft, axis: .vertical)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .lineLimit(1...3)
                        .onChange(of: draft) { _ in route = nil; message = nil }
                    Button("Examiner le lien") { inspect() }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Importer depuis Fichiers") { picking = true }
                    Text("Enregistre uniquement des vidéos que tu as le droit de télécharger.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let route {
                    switch route {
                    case let .direct(url, host):
                        Section("Fichier vidéo direct") {
                            Text(host).font(.footnote).textSelection(.enabled)
                            Button("Télécharger pour prévisualiser") { asking = true }
                                .confirmationDialog("Télécharger depuis \(host) ?", isPresented: $asking, titleVisibility: .visible) {
                                    Button("Télécharger") { download(url, host: host) }
                                    Button("Annuler", role: .cancel) {}
                                } message: { Text("L’iPhone contacte uniquement ce site. Rien n’est enregistré dans Photos sans ton accord.") }
                        }
                    case let .platform(name, url):
                        Section(name) {
                            Text("Ce lien ouvre une page, pas un fichier vidéo. Utilise les options officielles de la plateforme si elles sont disponibles. Si tu as déjà le fichier, importe-le depuis Fichiers.")
                            Button("Ouvrir sur \(name)") { openURL(url) }
                        }
                    }
                }
                if let staged, let player {
                    Section("Aperçu local") {
                        VideoPlayer(player: player)
                            .frame(height: 180)
                            .accessibilityLabel("Aperçu de la vidéo importée")
                        Button(saved ? "Vidéo enregistrée" : "Enregistrer dans Photos") { save(staged) }
                            .disabled(saved)
                    }
                }
                if let action { ProgressView(action) }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .disabled(action != nil)
            .navigationTitle("Enregistrer une vidéo")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() }.disabled(action != nil) } }
            .interactiveDismissDisabled(action != nil)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.mpeg4Movie, .quickTimeMovie, .movie]) { result in
                switch result {
                case let .success(url): importMovie(url)
                case let .failure(error): message = error.localizedDescription
                }
            }
        }
        .onDisappear {
            if action == nil { clearPreview() }
        }
    }

    private func inspect() {
        do { route = try VideoLinkPolicy.classify(draft); message = nil }
        catch { route = nil; message = error.localizedDescription }
    }

    private func download(_ url: URL, host: String) {
        process("Vérification et téléchargement…") {
            try await VideoLinkTransfer.fetch(url, host: host)
        }
    }

    private func importMovie(_ url: URL) {
        process("Copie de la vidéo…") {
            try await Task.detached(priority: .userInitiated) { try VideoLinkFiles.importFile(url) }.value
        }
    }

    private func process(_ label: String, load: @escaping () async throws -> URL) {
        guard action == nil else { return }
        action = label
        message = nil
        Task {
            defer { action = nil }
            do {
                let file = try await load()
                do {
                    let asset = AVURLAsset(url: file)
                    let hasVideo = try await asset.loadTracks(withMediaType: .video).first != nil
                    let playable = try await asset.load(.isPlayable)
                    guard hasVideo, playable else { throw VideoLinkFailure.invalidMedia }
                } catch {
                    VideoLinkFiles.clean(file)
                    throw VideoLinkFailure.invalidMedia
                }
                clearPreview()
                staged = file
                player = AVPlayer(url: file)
            } catch {
                message = (error as? VideoLinkFailure)?.localizedDescription
                    ?? "Impossible d’obtenir la vidéo. Vérifie le lien ou essaie un fichier MP4 ou MOV."
            }
        }
    }

    private func clearPreview() {
        player?.pause()
        player = nil
        if let staged { VideoLinkFiles.clean(staged) }
        staged = nil
        saved = false
    }

    private func save(_ file: URL) {
        guard action == nil, !saved, file == staged else { return }
        guard let reason = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") as? String,
              !reason.isEmpty else { message = "L’accès d’ajout à Photos n’est pas configuré dans cette version."; return }
        action = "Enregistrement dans Photos…"
        message = nil
        Task {
            defer { action = nil }
            let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard permission == .authorized || permission == .limited else {
                message = "Photos n’a pas autorisé l’ajout. Tu peux modifier l’accès dans Réglages."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .video, fileURL: file, options: nil)
                }
                saved = true
                message = "Vidéo enregistrée dans Photos."
            } catch {
                message = "Photos n’a pas pu ajouter ce fichier. Essaie un MP4 ou MOV compatible."
            }
        }
    }
}

enum VideoLinkRoute: Equatable, Sendable {
    case direct(URL, host: String)
    case platform(String, officialURL: URL)
}

enum VideoLinkFailure: LocalizedError {
    case invalidLink, blockedHost, unsupportedLink, redirects, notDirect, tooLarge, invalidMedia
    var errorDescription: String? {
        switch self {
        case .invalidLink: return "Utilise un lien HTTPS sans identifiant ni mot de passe."
        case .blockedHost: return "Les adresses locales ou privées ne sont pas acceptées."
        case .unsupportedLink: return "Utilise un lien public direct vers un fichier MP4, M4V ou MOV. Les flux vidéo et les liens protégés ne sont pas pris en charge."
        case .redirects: return "Ce site redirige vers une autre adresse. Utilise le lien direct du fichier."
        case .notDirect: return "Le site n’a pas renvoyé un fichier vidéo public MP4, M4V ou MOV."
        case .tooLarge: return "La vidéo dépasse la taille maximale de 100 Mo."
        case .invalidMedia: return "Ce fichier vidéo n’est pas lisible sur cet iPhone."
        }
    }
}

enum VideoLinkPolicy {
    static let maxBytes: Int64 = 100_000_000
    static let suffixes: Set<String> = ["mp4", "m4v", "mov"]
    private static let platforms: [String: String] = [
        "youtube.com": "YouTube", "www.youtube.com": "YouTube", "m.youtube.com": "YouTube",
        "youtu.be": "YouTube", "music.youtube.com": "YouTube", "www.youtube-nocookie.com": "YouTube",
        "instagram.com": "Instagram", "www.instagram.com": "Instagram", "m.instagram.com": "Instagram",
        "facebook.com": "Facebook", "www.facebook.com": "Facebook", "m.facebook.com": "Facebook",
        "web.facebook.com": "Facebook", "fb.watch": "Facebook", "www.fb.watch": "Facebook"
    ]
    private static let serviceRoots = ["youtube.com", "youtube-nocookie.com", "youtu.be", "googlevideo.com",
                                       "instagram.com", "cdninstagram.com", "facebook.com", "fbcdn.net", "fb.watch",
                                       "video.xx.fbcdn.net", "fbsbx.com"]
    private static let localRoots = ["local", "localhost", "localdomain", "lan", "home", "internal",
                                     "intranet", "test", "invalid", "example", "onion", "arpa"]

    static func classify(_ raw: String) throws -> VideoLinkRoute {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let authority = value.dropFirst("https://".count).prefix { !"/?#".contains($0) }
        guard value.count <= 2_048, value.lowercased().hasPrefix("https://"),
              !authority.contains(":"), !authority.contains("@"), !authority.contains("%"), !value.contains("\\"),

              value.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0)
                                              && !CharacterSet.controlCharacters.contains($0) }),
              var parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil,
              let rawHost = parts.host, rawHost == parts.percentEncodedHost
        else { throw VideoLinkFailure.invalidLink }
        let host = rawHost.lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        guard host.utf8.count <= 253, labels.count > 1, labels.last?.first?.isLetter == true,
              labels.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 63 && $0.first != "-" && $0.last != "-"
                  && $0.unicodeScalars.allSatisfy({ allowed.contains($0) }) }),
              !localRoots.contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else { throw VideoLinkFailure.blockedHost }

        if let name = platforms[host] {
            // Validate the exact platform host; Safari handles the official page, not URLSession.
            let path = parts.path.lowercased()
            let segments = path.split(separator: "/")
            let isMediaPage: Bool
            switch name {
            case "YouTube":
                isMediaPage = host == "youtu.be" ? segments.count == 1
                    : (path == "/watch" || (segments.count >= 2 && ["shorts", "live", "embed"].contains(String(segments[0]))))
            case "Instagram":
                isMediaPage = segments.count >= 2 && ["p", "reel", "reels", "tv", "stories", "share"].contains(String(segments[0]))
            default:
                isMediaPage = host == "fb.watch" || host == "www.fb.watch" ? segments.count == 1
                    : (path == "/watch" || path == "/watch/" || path == "/video.php" || segments.contains("videos")
                       || (segments.count >= 2 && ["reel", "share"].contains(String(segments[0]))))
            }
            guard isMediaPage else { throw VideoLinkFailure.unsupportedLink }
            // Keep only the public video ID as needed; discard passwords, tracking and redirect parameters.
            let ids = (parts.queryItems ?? []).filter {
                $0.name == "v" && ($0.value?.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil)
            }
            parts.queryItems = ids.prefix(1).isEmpty ? nil : Array(ids.prefix(1))
            parts.fragment = nil
            guard let url = parts.url else { throw VideoLinkFailure.invalidLink }
            return .platform(name, officialURL: url)
        }
        guard !serviceRoots.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              parts.percentEncodedQuery == nil, let url = parts.url,
              suffixes.contains(url.pathExtension.lowercased())
        else { throw VideoLinkFailure.unsupportedLink }
        parts.fragment = nil
        guard let direct = parts.url else { throw VideoLinkFailure.invalidLink }
        return .direct(direct, host: host)
    }

    static func subtype(_ mimeType: String?) -> String? {
        switch mimeType?.lowercased() {
        case "video/mp4": return "mp4"
        case "video/x-m4v", "video/m4v": return "m4v"
        case "video/quicktime": return "mov"
        default: return nil
        }
    }

    static func permitsRedirect(_ candidate: URL?, from approvedHost: String, hops: Int) -> URL? {
        guard hops < 3, let candidate, let route = try? classify(candidate.absoluteString),
              case let .direct(newURL, host) = route, host == approvedHost else { return nil }
        return newURL
    }

    /// Check every address DNS returns, not just the first one (a mixed public/private answer is refused).
    static func requirePublicDNS(_ host: String) throws {
        var hint = addrinfo()
        hint.ai_family = AF_UNSPEC
        hint.ai_socktype = SOCK_STREAM
        var item: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hint, &item) == 0, let head = item else { throw VideoLinkFailure.blockedHost }
        defer { freeaddrinfo(head) }
        while let current = item {
            guard let address = current.pointee.ai_addr else { throw VideoLinkFailure.blockedHost }
            switch current.pointee.ai_family {
            case AF_INET:
                let v4 = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                let bytes = withUnsafeBytes(of: v4) { Array($0) }
                guard isPublicIPv4(bytes) else { throw VideoLinkFailure.blockedHost }
            case AF_INET6:
                let v6 = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                let bytes = withUnsafeBytes(of: v6) { Array($0) }
                guard isPublicIPv6(bytes) else { throw VideoLinkFailure.blockedHost }
            default: throw VideoLinkFailure.blockedHost
            }
            item = current.pointee.ai_next
        }
    }

    static func isPublicIPAddress(_ value: String) -> Bool {
        var ipv4 = in_addr()
        if inet_pton(AF_INET, value, &ipv4) == 1 { return withUnsafeBytes(of: ipv4) { isPublicIPv4(Array($0)) } }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, value, &ipv6) == 1 { return withUnsafeBytes(of: ipv6) { isPublicIPv6(Array($0)) } }
        return false
    }

    static func isPublicIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        let a = bytes[0], b = bytes[1], c = bytes[2]
        return !(a == 0 || a == 10 || a == 127 || a >= 224
            || (a == 100 && (64...127).contains(b)) || (a == 169 && b == 254)
            || (a == 172 && (16...31).contains(b)) || (a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99)))
            || (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100)))
            || (a == 203 && b == 0 && c == 113))
    }

    static func isPublicIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16, bytes[0] & 0xE0 == 0x20 else { return false } // Only global unicast.
        let a = bytes[0], b = bytes[1], c = bytes[2], d = bytes[3]
        return !(a == 0x20 && (b == 0x02 || (b == 0x01 && (c < 0x02 || (c == 0x0d && d == 0xb8)))))
    }
}

private enum VideoLinkFiles {
    static func allocate(ext: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LAM-VideoLink-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder.appendingPathComponent("Vidéo." + ext)
    }

    static func clean(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    static func validateSize(_ file: URL) throws {
        guard let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else {
            throw VideoLinkFailure.invalidMedia
        }
        guard Int64(bytes) <= VideoLinkPolicy.maxBytes else { throw VideoLinkFailure.tooLarge }
    }

    static func importFile(_ raw: URL) throws -> URL {
        let ext = raw.pathExtension.lowercased()
        guard raw.isFileURL, VideoLinkPolicy.suffixes.contains(ext) else { throw VideoLinkFailure.invalidMedia }
        let accessing = raw.startAccessingSecurityScopedResource()
        defer { if accessing { raw.stopAccessingSecurityScopedResource() } }
        let dest = try allocate(ext: ext)
        var coordinationError: NSError?
        var transferred: Result<Void, Error> = .failure(VideoLinkFailure.invalidMedia)
        NSFileCoordinator().coordinate(readingItemAt: raw, options: [], error: &coordinationError) { real in
            transferred = Result {
                try validateSize(real)
                try FileManager.default.copyItem(at: real, to: dest)
            }
        }
        do {
            if let coordinationError { throw coordinationError }
            try transferred.get()
            return dest
        } catch { clean(dest); throw error }
    }
}

/// No background session, disk persistence, cookies, credentials, or cross-host redirects.
private final class VideoLinkTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let approvedHost: String
    private var redirectCount = 0
    private var candidate: URL?
    private var verifiedConnection = false
    private var continuation: CheckedContinuation<URL, Error>?

    private init(host: String, completion: CheckedContinuation<URL, Error>) {
        self.approvedHost = host
        self.continuation = completion
    }

    static func fetch(_ url: URL, host: String) async throws -> URL {
        guard let intent = try? VideoLinkPolicy.classify(url.absoluteString),
              case let .direct(checkedURL, parsedHost) = intent, parsedHost == host else {
            throw VideoLinkFailure.invalidLink
        }
        try await Task.detached(priority: .userInitiated) { try VideoLinkPolicy.requirePublicDNS(host) }.value
        return try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<URL, Error>) in
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = 180
            config.httpAdditionalHeaders = ["Accept": "video/mp4, video/x-m4v, video/quicktime"]
            let delegate = VideoLinkTransfer(host: host, completion: waiter)
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
            session.downloadTask(with: checkedURL).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest proposed: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let next = VideoLinkPolicy.permitsRedirect(proposed.url, from: approvedHost, hops: redirectCount),
              (try? VideoLinkPolicy.requirePublicDNS(approvedHost)) != nil else {
            completionHandler(nil)
            fail(.redirects, task: task, session: session)
            return
        }
        redirectCount += 1
        var clean = URLRequest(url: next, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        clean.httpShouldHandleCookies = false
        clean.setValue("video/mp4, video/x-m4v, video/quicktime", forHTTPHeaderField: "Accept")
        completionHandler(clean)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        decideChallenge(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        decideChallenge(challenge, completionHandler)
    }

    private func decideChallenge(_ challenge: URLAuthenticationChallenge,
                                 _ complete: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let isExpectedTLS = challenge.protectionSpace.host.lowercased() == approvedHost
            && challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        complete(isExpectedTLS ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > VideoLinkPolicy.maxBytes || totalBytesExpectedToWrite > VideoLinkPolicy.maxBytes {
            fail(.tooLarge, task: downloadTask, session: session)
        } else if let response = downloadTask.response as? HTTPURLResponse,
                  response.statusCode != 200 || VideoLinkPolicy.subtype(response.mimeType) == nil {
            fail(.notDirect, task: downloadTask, session: session)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard continuation != nil else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  response.url?.host?.lowercased() == approvedHost, let ext = VideoLinkPolicy.subtype(response.mimeType)
            else { throw VideoLinkFailure.notDirect }
            try VideoLinkFiles.validateSize(location)
            let target = try VideoLinkFiles.allocate(ext: ext)
            do { try FileManager.default.moveItem(at: location, to: target) }
            catch { VideoLinkFiles.clean(target); throw error }
            candidate = target
        } catch { finish(.failure(error), session: session) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let transactions = metrics.transactionMetrics
        verifiedConnection = !transactions.isEmpty && transactions.allSatisfy {
            guard !$0.isProxyConnection, let ip = $0.remoteAddress else { return false }
            return VideoLinkPolicy.isPublicIPAddress(ip)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let file = candidate {
            candidate = nil
            if error == nil && verifiedConnection { finish(.success(file), session: session); return }
            VideoLinkFiles.clean(file)
        }
        finish(.failure(error ?? VideoLinkFailure.blockedHost), session: session)
    }

    private func fail(_ error: VideoLinkFailure, task: URLSessionTask, session: URLSession) {
        task.cancel()
        finish(.failure(error), session: session)
    }

    private func finish(_ result: Result<URL, Error>, session: URLSession) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
        session.finishTasksAndInvalidate()
    }
}
