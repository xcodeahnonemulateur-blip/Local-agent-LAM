#if os(iOS) && LAM_STAFF_PILOT
import AuthenticationServices
import Foundation
import PhotosUI
import Security
import SwiftUI
import UIKit

// MARK: - Entry points

@MainActor enum LAMStaffPilot {
    private static let expectedEndpoint = "https://lam-bug-relay.yoelcohen069.workers.dev"
    private static var visibleScreens = 0
    private static var lastDismissal: TimeInterval?
    /// Set by « Se déconnecter »; reconnecting needs a full relaunch of the app.
    static var signedOutThisLaunch = false
    /// An invitation code received through localagentllm://staff-invite/<code>.
    static var pendingInvite: String?

    static var captureBlocked: Bool {
        visibleScreens > 0 || lastDismissal.map { ProcessInfo.processInfo.systemUptime - $0 < 1 } == true
    }
    static func reportVisibility(_ visible: Bool) {
        if visible {
            visibleScreens += 1
        } else {
            visibleScreens = max(0, visibleScreens - 1)
            lastDismissal = ProcessInfo.processInfo.systemUptime
        }
    }

    static var endpoint: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "LAMStaffPilotEndpoint") as? String,
              raw == expectedEndpoint else { return nil }
        return URL(string: expectedEndpoint)
    }

    /// localagentllm://staff-invite/<64 hex>: keeps the code in memory only and opens Staff.
    static func handleInvite(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "localagentllm", url.host?.lowercased() == "staff-invite" else { return false }
        let code = url.lastPathComponent
        guard endpoint != nil, code.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil else { return true }
        pendingInvite = code
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController
        else { return true }
        var top = root
        while let next = top.presentedViewController { top = next }
        let host = UIHostingController(rootView: NavigationView { LAMStaffView(closable: true) }.navigationViewStyle(.stack))
        top.present(host, animated: true)
        return true
    }
}

// MARK: - Session kept on this iPhone (Keychain, this device only)

private enum LAMStaffSessionStore {
    private static let service = "com.localagentllm.staff"
    private static let account = "session"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let text = String(data: data, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "|")
        guard parts.count == 2, let expiry = TimeInterval(parts[1]), expiry > Date().timeIntervalSince1970,
              parts[0].range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil else {
            clear()
            return nil
        }
        return String(parts[0])
    }

    static func save(_ token: String, expiresAt: Int) {
        clear()
        var item = query
        item[kSecValueData as String] = Data("\(token)|\(expiresAt)".utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}

// MARK: - Network

private final class LAMStaffNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LAMStaffReport: Decodable, Identifiable, Equatable {
    let id: String
    let device: String
    let created_at: Int
    let blocked: Bool
    let trusted: Bool
}

struct LAMStaffAdmin: Decodable, Identifiable, Equatable {
    let id: String
    let role: String
    let name: String
    let joined_at: Int
    let invited_by: String?
    let isMe: Bool
    let removable: Bool
    var isSupervisor: Bool { role == "supervisor" }

    private enum CodingKeys: String, CodingKey {
        case id, role, name, joined_at, invited_by, removable
        case isMe = "self"
    }
}

struct LAMStaffInvite: Decodable, Equatable {
    let created_at: Int
    let expires_at: Int
}

struct LAMStaffHold: Decodable, Identifiable, Equatable {
    let installation: String
    let until: Int
    var id: String { installation }
}

struct LAMStaffReportDetail: Decodable, Equatable {
    let description: String
    let reporter: String
    let build: String
    let model: String
    let created_at: Int
    let captures: [String]
    var images: [UIImage] { captures.compactMap { Data(base64Encoded: $0).flatMap(UIImage.init(data:)) } }
}

private struct LAMStaffJSON: Decodable {
    let code: String
    let report: LAMStaffReportDetail?
    let chatgpt: Bool?
    let claude: Bool?
    let reply: String?
    let slack_misses: Int?
    let nonce: String?
    let session: String?
    let expires_at: Int?
    let role: String?
    let name: String?
    let joined_at: Int?
    let id: String?
    let link: String?
    let reports: [LAMStaffReport]?
    let admins: [LAMStaffAdmin]?
    let invites: [LAMStaffInvite]?
    let blocked: [LAMStaffHold]?
}

private enum LAMStaffAPI {
    private static let delegate = LAMStaffNoRedirect()

    static func send(_ path: String, data: [String: Any] = [:], bearer: String? = nil) async throws -> (Int, LAMStaffJSON) {
        guard let endpoint = await LAMStaffPilot.endpoint else { throw URLError(.unsupportedURL) }
        let url = endpoint.appendingPathComponent("v1").appendingPathComponent("staff").appendingPathComponent(path)
        var post = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { post.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        post.httpBody = try JSONSerialization.data(withJSONObject: data)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let client = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { client.finishTasksAndInvalidate() }
        let (stream, response) = try await client.bytes(for: post)
        guard let http = response as? HTTPURLResponse, http.url == url,
              ![301, 302, 303, 307, 308].contains(http.statusCode),
              http.mimeType == "application/json" else { throw URLError(.badServerResponse) }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < 1_500_000 else { throw URLError(.dataLengthExceedsMaximum) }
            bytes.append(byte)
        }
        return (http.statusCode, try JSONDecoder().decode(LAMStaffJSON.self, from: bytes))
    }
}

// MARK: - Model

@MainActor final class LAMStaffModel: ObservableObject {
    enum Phase: Equatable { case checking, signIn, denied, retry, signedOut, ready }

    @Published var phase: Phase = .checking
    @Published var nonce: String?
    @Published var busy = false
    @Published var notice: String?
    @Published var role = ""
    @Published var name = ""
    @Published var joinedAt = 0
    @Published var publicID = ""
    @Published var reports: [LAMStaffReport] = []
    @Published var admins: [LAMStaffAdmin] = []
    @Published var invites: [LAMStaffInvite] = []
    @Published var holds: [LAMStaffHold] = []
    @Published var shareLink: URL?

    /// The nonce actually placed in the Apple request; the answer is checked against it.
    private var requestedNonce: String?
    private var token: String?
    var isSupervisor: Bool { role == "supervisor" }
    var invite: String? { LAMStaffPilot.pendingInvite }

    func start() {
        guard phase == .checking || phase == .retry else { return }
        if LAMStaffPilot.signedOutThisLaunch { phase = .signedOut; return }
        if let saved = LAMStaffSessionStore.load(), invite == nil {
            token = saved
            Task { await loadEverything() }
        } else {
            Task { await prepareSignIn() }
        }
    }

    func prepareSignIn() async {
        nonce = nil
        do {
            let (_, reply) = try await LAMStaffAPI.send("challenge")
            if reply.code == "challenge", let value = reply.nonce, value.count == 64 {
                nonce = value
                phase = .signIn
            } else { phase = .retry }
        } catch { phase = .retry }
    }

    func configure(_ request: ASAuthorizationAppleIDRequest) {
        requestedNonce = nonce
        request.requestedScopes = [.fullName]
        request.nonce = nonce
    }

    func complete(_ result: Result<ASAuthorization, Error>) {
        guard let used = requestedNonce else { return }
        requestedNonce = nil
        guard case let .success(authorization) = result,
              let credentials = authorization.credential as? ASAuthorizationAppleIDCredential,
              let bytes = credentials.identityToken, let identity = String(data: bytes, encoding: .utf8) else {
            Task { await prepareSignIn() }
            return
        }
        let given = credentials.fullName?.givenName ?? LAMLocalNickname.current
        busy = true
        Task {
            defer { busy = false }
            var body: [String: Any] = ["nonce": used, "identity_token": identity]
            if let code = invite {
                body["invite"] = code
                if let given, !given.isEmpty { body["name"] = String(given.prefix(40)) }
            }
            do {
                let (_, reply) = try await LAMStaffAPI.send("sign-in", data: body)
                switch reply.code {
                case "authorized":
                    guard let session = reply.session, session.count == 64 else { phase = .retry; return }
                    LAMStaffPilot.pendingInvite = nil
                    token = session
                    LAMStaffSessionStore.save(session, expiresAt: reply.expires_at ?? Int(Date().timeIntervalSince1970) + 86_400)
                    await loadEverything()
                case "not_staff":
                    phase = .denied
                case "invite_invalid":
                    LAMStaffPilot.pendingInvite = nil
                    notice = "Cette invitation n’est plus valable. Demande un nouveau lien."
                    phase = .denied
                default:
                    // Expired attempt or temporary outage: never shown as a refusal.
                    phase = .retry
                }
            } catch { phase = .retry }
        }
    }

    func loadEverything() async {
        guard let token else { phase = .signIn; return }
        do {
            let (status, me) = try await LAMStaffAPI.send("me", bearer: token)
            guard me.code == "me", let role = me.role else {
                if status == 401 { expireSession() } else { phase = .retry }
                return
            }
            self.role = role
            name = me.name ?? ""
            joinedAt = me.joined_at ?? 0
            publicID = me.id ?? ""
            // The server renews the session at each opening; keep the new end date with it.
            if let until = me.expires_at { LAMStaffSessionStore.save(token, expiresAt: until) }
            phase = .ready
            await refresh()
            #if LAM_BUG_RELAY_PILOT
            // The creator's own installation sends without weekly limits.
            if isSupervisor, let device = LAMReportInstallation.currentID() {
                _ = try? await LAMStaffAPI.send("trust-device", data: ["installation": device], bearer: token)
            }
            #endif
        } catch { phase = .retry }
    }

    func refresh() async {
        guard let token else { return }
        if let r = try? await LAMStaffAPI.send("reports", bearer: token).1, r.code == "reports" { reports = r.reports ?? [] }
        if let a = try? await LAMStaffAPI.send("admins", bearer: token).1, a.code == "admins" {
            admins = a.admins ?? []
            invites = a.invites ?? []
        }
        if let l = try? await LAMStaffAPI.send("limits", bearer: token).1, l.code == "limits" { holds = l.blocked ?? [] }
    }

    func loadReport(_ report: LAMStaffReport) async -> LAMStaffReportDetail? {
        guard let token else { return nil }
        let reply = try? await LAMStaffAPI.send("report", data: ["id": report.id, "installation": report.device], bearer: token).1
        return reply?.code == "report" ? reply?.report : nil
    }

    func agentsAvailable() async -> (chatgpt: Bool, claude: Bool) {
        guard let token, let reply = try? await LAMStaffAPI.send("agents", bearer: token).1, reply.code == "agents" else { return (false, false) }
        return (reply.chatgpt ?? false, reply.claude ?? false)
    }

    func ask(_ agent: String, about report: LAMStaffReport) async -> String {
        guard let token else { return "Session terminée. Reconnecte-toi." }
        do {
            let (_, reply) = try await LAMStaffAPI.send("ask-agent", data: ["id": report.id, "installation": report.device, "agent": agent],
                                                         bearer: token)
            switch reply.code {
            case "agent_reply": return reply.reply ?? ""
            case "agent_not_configured": return "Cet agent n’est pas encore connecté : sa clé doit être ajoutée sur le serveur."
            case "agent_quota": return "Limite du jour atteinte pour l’agent. Réessaie demain."
            case "unknown_report": return "Ce signalement n’est plus disponible (gardé 14 jours)."
            default: return "L’agent n’a pas répondu. Réessaie dans un moment."
            }
        } catch { return "L’agent n’a pas répondu. Réessaie dans un moment." }
    }

    func createInvite() {
        guard let token, isSupervisor else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let (_, reply) = try await LAMStaffAPI.send("invite", bearer: token)
                if reply.code == "invite", let raw = reply.link, let url = URL(string: raw),
                   url.scheme == "https", url.host == LAMStaffPilot.endpoint?.host {
                    shareLink = url
                    await refresh()
                } else if reply.code == "too_many_invites" {
                    notice = "Trop d’invitations en attente. Annule-les avant d’en créer une autre."
                } else { notice = "Le lien n’a pas pu être créé. Réessaie." }
            } catch { notice = "Le lien n’a pas pu être créé. Réessaie." }
        }
    }

    func purgeReports() {
        guard let token, isSupervisor else { return }
        busy = true
        Task {
            defer { busy = false }
            let reply = try? await LAMStaffAPI.send("purge-reports", data: ["confirm": "supprimer"], bearer: token).1
            notice = reply?.code == "purged" ? Self.deletedMessage(all: true, slackMisses: reply?.slack_misses ?? 0)
                                             : "La suppression n’a pas abouti. Réessaie."
            await refresh()
        }
    }

    static func deletedMessage(all: Bool, slackMisses: Int) -> String {
        let done = all ? "Tous les signalements ont été supprimés de l’app, du serveur et de Slack."
                       : "Le signalement a été supprimé de l’app, du serveur et de Slack."
        return slackMisses == 0 ? done
            : done + " \(slackMisses) élément(s) Slack plus anciens n’ont pas pu être retirés : supprime-les à la main dans #bugs-lam."
    }

    /// Deletes one report everywhere; returns true when the server confirmed it.
    func deleteReport(_ report: LAMStaffReport) async -> Bool {
        guard let token, isSupervisor else { return false }
        let reply = try? await LAMStaffAPI.send("delete-report", data: ["id": report.id, "installation": report.device], bearer: token).1
        guard reply?.code == "deleted" else {
            notice = "La suppression n’a pas abouti. Réessaie."
            return false
        }
        reports.removeAll { $0.id == report.id && $0.device == report.device }
        if let misses = reply?.slack_misses, misses > 0 { notice = Self.deletedMessage(all: false, slackMisses: misses) }
        await refresh()
        return true
    }

    func cancelInvites() {
        guard let token else { return }
        Task {
            _ = try? await LAMStaffAPI.send("invite-cancel", bearer: token)
            await refresh()
        }
    }

    func remove(_ admin: LAMStaffAdmin) {
        guard let token, admin.removable else { return }
        busy = true
        Task {
            defer { busy = false }
            let result = try? await LAMStaffAPI.send("remove-admin", data: ["id": admin.id], bearer: token)
            if result?.1.code != "updated" { notice = "L’administrateur n’a pas été retiré. Réessaie." }
            await refresh()
        }
    }

    func unblock(_ hold: LAMStaffHold) {
        guard let token, isSupervisor else { return }
        Task {
            _ = try? await LAMStaffAPI.send("unblock", data: ["installation": hold.installation], bearer: token)
            await refresh()
        }
    }

    func signOut() {
        let old = token
        token = nil
        LAMStaffSessionStore.clear()
        LAMStaffPilot.signedOutThisLaunch = true
        phase = .signedOut
        reports = []; admins = []; invites = []; holds = []
        if let old { Task { _ = try? await LAMStaffAPI.send("sign-out", bearer: old) } }
    }

    private func expireSession() {
        token = nil
        LAMStaffSessionStore.clear()
        Task { await prepareSignIn() }
    }
}

// MARK: - Shared look

private enum LAMStaffLook {
    static let gold = Color(red: 1, green: 0.84, blue: 0.04)
    static let card = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    static let raised = Color(red: 44 / 255, green: 44 / 255, blue: 46 / 255)
    static let danger = Color(red: 1, green: 0.41, blue: 0.38)

    static func roleLabel(_ role: String) -> String { role == "supervisor" ? "Superviseur · Créateur" : "Administrateur" }
    static func day(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }
    static func shortID(_ value: String) -> String { value.count > 8 ? "\(value.prefix(4))…\(value.suffix(4))" : value }
}

/// The admin's own photo, kept only on this iPhone (never sent to the server).
@MainActor final class LAMStaffPhotoStore: ObservableObject {
    static let shared = LAMStaffPhotoStore()
    @Published private(set) var image: UIImage?
    private var url: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("lam-staff-avatar.jpg")
    }

    private init() {
        if let url, let data = try? Data(contentsOf: url) { image = UIImage(data: data) }
    }

    func set(_ picked: UIImage) {
        let side: CGFloat = 320
        let scale = side / max(1, min(picked.size.width, picked.size.height))
        let size = CGSize(width: picked.size.width * scale, height: picked.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            picked.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        guard var url, let data = resized.jpegData(compressionQuality: 0.8) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        image = resized
    }

    func clear() {
        if let url { try? FileManager.default.removeItem(at: url) }
        image = nil
    }
}

private struct LAMStaffPhotoPicker: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: LAMStaffPhotoPicker
        init(_ parent: LAMStaffPhotoPicker) { self.parent = parent }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let done = parent.dismiss
            guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { done(); return }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async {
                    if let image = object as? UIImage { self.parent.onPick(image) }
                    done()
                }
            }
        }
    }
}

private struct LAMStaffAvatar: View {
    let name: String
    let supervisor: Bool
    var size: CGFloat = 44
    var isMe = false
    @ObservedObject private var photos = LAMStaffPhotoStore.shared

    var body: some View {
        Group {
            if isMe, let image = photos.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
            }
        }
        .frame(width: size, height: size)
        .background(LAMStaffLook.raised)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(supervisor ? LAMStaffLook.gold : Color.clear, lineWidth: size > 60 ? 3 : 2))
        .accessibilityHidden(true)
    }
}

private struct LAMStaffBadge: View {
    let role: String
    var body: some View {
        Text(LAMStaffLook.roleLabel(role))
            .font(.caption.weight(.bold))
            .foregroundColor(role == "supervisor" ? Color(red: 0.11, green: 0.07, blue: 0) : Color(red: 0.39, green: 0.82, blue: 1))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(role == "supervisor" ? LAMStaffLook.gold : Color(red: 0.04, green: 0.16, blue: 0.29), in: Capsule())
    }
}

private struct LAMStaffShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: ["Invitation administrateur Local Agent LAM (valable 24 h) :", url],
                                 applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Staff screen

struct LAMStaffView: View {
    var closable = false
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = LAMStaffModel()
    @State private var confirmSignOut = false
    @State private var showAdmins = false
    @State private var confirmPurge = false

    var body: some View {
        content
            .navigationTitle("Staff")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if model.phase == .ready { accountMenu }
                    else if closable { Button("Fermer") { dismiss() } }
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                LAMStaffPilot.reportVisibility(true)
                model.start()
            }
            .onDisappear { LAMStaffPilot.reportVisibility(false) }
            .sheet(item: Binding(get: { model.shareLink.map { LAMStaffLinkBox(url: $0) } },
                                 set: { if $0 == nil { model.shareLink = nil } })) { box in
                LAMStaffShareSheet(url: box.url)
            }
            .confirmationDialog("Se déconnecter de Staff ?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Se déconnecter", role: .destructive) { model.signOut() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Pour te reconnecter, il faudra fermer complètement l’app puis la rouvrir.")
            }
            .alert("Voulez-vous supprimer tous les signalements de bug ?", isPresented: $confirmPurge) {
                Button("Oui, tout supprimer", role: .destructive) { model.purgeReports() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Tous les signalements seront supprimés de l’app, du serveur et de Slack. Cette action est définitive.")
            }
            .alert("Staff", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.notice ?? "") }
    }

    private var content: some View {
        ZStack {
            NavigationLink(destination: LAMStaffAdminsScreen(model: model), isActive: $showAdmins) { EmptyView() }
                .hidden()
            phaseContent
        }
    }

    @ViewBuilder private var phaseContent: some View {
        switch model.phase {
        case .checking:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .signIn:
            LAMStaffSignInScreen(model: model)
        case .denied:
            LAMStaffDeniedScreen(close: closable ? { dismiss() } : nil)
        case .retry:
            LAMStaffMessageScreen(symbol: "arrow.clockwise.circle", title: "La connexion a expiré",
                                  message: "Ce n’est pas un refus. Touche « Réessayer » pour te connecter à nouveau.",
                                  action: "Réessayer") { model.start() }
        case .signedOut:
            LAMStaffMessageScreen(symbol: "power.circle", title: "Tu es déconnecté",
                                  message: "Pour te reconnecter, ferme complètement l’app (balaie-la vers le haut), puis rouvre-la.",
                                  action: nil, perform: {})
        case .ready:
            LAMStaffHomeScreen(model: model)
        }
    }

    private var accountMenu: some View {
        Menu {
            Section {
                Label(model.name, systemImage: "person.crop.circle")
                Text(LAMStaffLook.roleLabel(model.role))
            }
            Button { showAdmins = true } label: { Label("Administrateurs", systemImage: "person.2") }
            if model.isSupervisor {
                Button { model.createInvite() } label: { Label("Ajouter un administrateur", systemImage: "plus") }
            }
            if model.isSupervisor {
                Button(role: .destructive) { confirmPurge = true } label: {
                    Label("Corbeille · Signalements", systemImage: "trash")
                }
            }
            Button(role: .destructive) { confirmSignOut = true } label: {
                Label("Se déconnecter", systemImage: "power")
            }
        } label: {
            LAMStaffAvatar(name: model.name, supervisor: model.isSupervisor, size: 34, isMe: true)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Compte de \(model.name)")
    }
}

private struct LAMStaffLinkBox: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct LAMStaffSignInScreen: View {
    @ObservedObject var model: LAMStaffModel

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            if model.invite != nil {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 96)).foregroundColor(LAMStaffLook.raised)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 36)).foregroundColor(Color(red: 0.04, green: 0.52, blue: 1))
                        .background(Circle().fill(Color.black))
                }
                .accessibilityHidden(true)
                Text("Tu es invité à devenir administrateur")
                    .font(.title2.weight(.bold)).multilineTextAlignment(.center)
                Text("Connecte-toi avec ton compte Apple pour accepter. L’invitation ne sert qu’une fois.")
                    .font(.body).foregroundColor(.secondary).multilineTextAlignment(.center)
            } else {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 64)).foregroundColor(Color(red: 0.37, green: 0.36, blue: 0.9))
                    .accessibilityHidden(true)
                Text("Accès réservé")
                    .font(.title2.weight(.bold))
                Text("Staff est réservé au créateur de Local Agent LAM et aux administrateurs qu’il a invités.")
                    .font(.body).foregroundColor(.secondary).multilineTextAlignment(.center)
            }
            Spacer()
            if model.nonce != nil {
                SignInWithAppleButton(.signIn, onRequest: { model.configure($0) }, onCompletion: { model.complete($0) })
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .disabled(model.busy)
            }
            if model.busy { ProgressView() }
        }
        .padding(24)
    }
}

private struct LAMStaffDeniedScreen: View {
    let close: (() -> Void)?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                Circle().fill(LAMStaffLook.card).frame(width: 150, height: 150)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 2))
                Image(systemName: "face.dashed")
                    .font(.system(size: 64, weight: .light)).foregroundColor(Color(white: 0.63))
                Image(systemName: "drop.fill")
                    .font(.system(size: 18)).foregroundColor(Color(red: 0.39, green: 0.82, blue: 1))
                    .offset(x: 26, y: 6)
            }
            .accessibilityHidden(true)
            Text("Désolé, tu ne peux pas accéder à Staff")
                .font(.title2.weight(.bold)).multilineTextAlignment(.center)
            Text("Ce compte Apple n’est pas reconnu par le serveur. Staff est réservé au créateur de Local Agent LAM.")
                .font(.body).foregroundColor(Color(white: 0.82)).multilineTextAlignment(.center)
            Spacer()
            if let close {
                Button(action: close) {
                    Text("Fermer").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
    }
}

private struct LAMStaffMessageScreen: View {
    let symbol: String
    let title: String
    let message: String
    let action: String?
    let perform: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: symbol).font(.system(size: 56)).foregroundColor(.secondary).accessibilityHidden(true)
            Text(title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
            Text(message).font(.body).foregroundColor(.secondary).multilineTextAlignment(.center)
            Spacer()
            if let action {
                Button(action: perform) {
                    Text(action).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
    }
}

private struct LAMStaffHomeScreen: View {
    @ObservedObject var model: LAMStaffModel
    @State private var choosePhoto = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Button { choosePhoto = true } label: {
                        LAMStaffAvatar(name: model.name, supervisor: model.isSupervisor, size: 64, isMe: true)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "camera.fill").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                    .frame(width: 22, height: 22).background(Color.blue, in: Circle())
                                    .overlay(Circle().strokeBorder(Color.black, lineWidth: 2))
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Changer ma photo")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.name).font(.title2.weight(.bold))
                        LAMStaffBadge(role: model.role)
                        if !model.publicID.isEmpty {
                            Text("ID LAM-\(String(model.publicID.prefix(8)).uppercased())")
                                .font(.caption.monospaced()).foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.vertical, 6)
                Label("Connecté sur cet iPhone jusqu’à « Se déconnecter »", systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section {
                HStack(spacing: 10) {
                    stat("\(model.reports.count)", "Rapports · 14 j")
                    stat("\(model.holds.count)", "Bloqués 24 h")
                    stat(model.isSupervisor ? "∞" : "—", "Mes envois")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                NavigationLink(destination: LAMStaffReportsScreen(model: model)) {
                    row("Signalements", "photo.on.rectangle", Color(red: 0.04, green: 0.52, blue: 1), "\(model.reports.count)")
                }
                NavigationLink(destination: LAMStaffHoldsScreen(model: model)) {
                    row("Installations bloquées", "nosign", .orange, "\(model.holds.count)")
                }
                NavigationLink(destination: LAMStaffAdminsScreen(model: model)) {
                    row("Administrateurs", "person.2.fill", Color(red: 0.75, green: 0.35, blue: 0.95), "\(model.admins.count)")
                }
            }
            Section(footer: Text("Les autres installations sont bloquées 24 h après 10 rapports en 7 jours. Ton iPhone de créateur n’a pas de limite.")) {
                row("Limites d’envoi", "chart.bar.fill", Color(red: 0.39, green: 0.82, blue: 1), "10 / 7 j")
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await model.refresh() }
        .sheet(isPresented: $choosePhoto) {
            LAMStaffPhotoPicker { LAMStaffPhotoStore.shared.set($0) }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold))
            Text(label).font(.caption).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(LAMStaffLook.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func row(_ title: String, _ icon: String, _ tint: Color, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
            Spacer()
            Text(detail).foregroundColor(.secondary)
        }
        .frame(minHeight: 36)
    }
}

private struct LAMStaffReportsScreen: View {
    @ObservedObject var model: LAMStaffModel
    @State private var confirmPurge = false

    var body: some View {
        List {
            if model.reports.isEmpty {
                Text("Aucun signalement reçu ces 14 derniers jours.").foregroundColor(.secondary)
            }
            ForEach(model.reports) { report in
                NavigationLink(destination: LAMStaffReportDetailScreen(model: model, report: report)) {
                HStack(spacing: 12) {
                LAMStaffReportThumbnail(model: model, report: report)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if report.trusted { tag("Mon iPhone", LAMStaffLook.gold, dark: true) }
                        if report.blocked { tag("Bloqué", LAMStaffLook.danger, dark: false) }
                        Text(LAMStaffLook.day(report.created_at), style: .relative).font(.caption).foregroundColor(.secondary)
                    }
                    Text(LAMStaffReportThumbnail.caption(for: report)).font(.body).lineLimit(2)
                    Text("Installation \(LAMStaffLook.shortID(report.device))")
                        .font(.caption.monospaced()).foregroundColor(.secondary)
                }
                }
                .padding(.vertical, 4)
                }
            }
            Section(footer: Text("Chaque signalement est aussi envoyé dans le Slack privé #bugs-lam. Son texte et ses captures restent lisibles ici 14 jours.")) {
                EmptyView()
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Signalements")
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if model.isSupervisor {
                    Menu {
                        Button(role: .destructive) { confirmPurge = true } label: {
                            Label("Supprimer tous les signalements", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 20))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Options des signalements")
                    .disabled(model.busy || model.reports.isEmpty)
                }
            }
        }
        .alert("Êtes-vous sûr ?", isPresented: $confirmPurge) {
            Button("Oui", role: .destructive) { model.purgeReports() }
            Button("Non", role: .cancel) {}
        } message: {
            Text("Tous les signalements de bug seront supprimés de l’app, du serveur et de Slack.")
        }
    }

    private func tag(_ text: String, _ color: Color, dark: Bool) -> some View {
        Text(text).font(.caption2.weight(.bold))
            .foregroundColor(dark ? Color(red: 0.11, green: 0.07, blue: 0) : .white)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color, in: Capsule())
    }
}

private struct LAMStaffHoldsScreen: View {
    @ObservedObject var model: LAMStaffModel

    var body: some View {
        List {
            if model.holds.isEmpty {
                Text("Aucune installation bloquée.").foregroundColor(.secondary)
            }
            ForEach(model.holds) { hold in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Installation \(LAMStaffLook.shortID(hold.installation))").font(.body.monospaced())
                        HStack(spacing: 4) {
                            Text("Débloquée dans")
                            Text(LAMStaffLook.day(hold.until), style: .relative)
                        }
                        .font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    if model.isSupervisor {
                        Button("Débloquer") { model.unblock(hold) }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Installations bloquées")
        .refreshable { await model.refresh() }
    }
}

private struct LAMStaffAdminsScreen: View {
    @ObservedObject var model: LAMStaffModel

    var body: some View {
        List {
            Section {
                ForEach(model.admins) { admin in
                    NavigationLink(destination: LAMStaffAdminProfileScreen(model: model, adminID: admin.id)) {
                        HStack(spacing: 12) {
                            LAMStaffAvatar(name: admin.name, supervisor: admin.isSupervisor, size: 44, isMe: admin.isMe)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(admin.isMe ? "\(admin.name) (toi)" : admin.name).font(.body.weight(.semibold))
                                Text(admin.isSupervisor ? "Superviseur · Créateur · ne peut pas être retiré"
                                                        : "Administrateur · depuis le \(LAMStaffLook.day(admin.joined_at).formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption)
                                    .foregroundColor(admin.isSupervisor ? LAMStaffLook.gold : .secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if model.isSupervisor {
                Section(footer: Text("Le lien est valable 24 h et ne sert qu’une fois. Seul le superviseur peut inviter ou retirer un administrateur.")) {
                    Button { model.createInvite() } label: {
                        Label("Ajouter un administrateur", systemImage: "plus.circle.fill")
                    }
                    .disabled(model.busy)
                    ForEach(model.invites, id: \.created_at) { invite in
                        HStack(spacing: 4) {
                            Text("Invitation en attente · expire")
                            Text(LAMStaffLook.day(invite.expires_at), style: .relative)
                        }
                        .font(.footnote).foregroundColor(.secondary)
                    }
                    if !model.invites.isEmpty {
                        Button("Annuler les invitations en attente", role: .destructive) { model.cancelInvites() }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Administrateurs")
        .refreshable { await model.refresh() }
    }
}

private struct LAMStaffAdminProfileScreen: View {
    @ObservedObject var model: LAMStaffModel
    let adminID: String
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false

    private var admin: LAMStaffAdmin? { model.admins.first { $0.id == adminID } }

    var body: some View {
        List {
            if let admin {
                Section {
                    VStack(spacing: 10) {
                        LAMStaffAvatar(name: admin.name, supervisor: admin.isSupervisor, size: 104, isMe: admin.isMe)
                        Text(admin.name).font(.title.weight(.bold))
                        LAMStaffBadge(role: admin.role)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }
                Section {
                    info(admin.isSupervisor ? "Rôle" : "A rejoint",
                         admin.isSupervisor ? "Créateur de Local Agent LAM"
                                            : LAMStaffLook.day(admin.joined_at).formatted(date: .long, time: .shortened))
                    if let inviter = admin.invited_by { info("Invité par", inviter) }
                    info("Connexion", "Compte Apple vérifié")
                }
                if admin.isSupervisor {
                    Section {
                        Label("Le superviseur a créé l’application. Il ne peut pas être retiré.", systemImage: "lock.fill")
                            .font(.footnote).foregroundColor(Color(white: 0.82))
                    }
                } else if admin.removable {
                    Section(footer: Text("\(admin.name) perd l’accès à Staff tout de suite, sur tous ses appareils.")) {
                        Button(role: .destructive) { confirmRemove = true } label: {
                            Label("Retirer l’administration", systemImage: "person.badge.minus")
                        }
                        .disabled(model.busy)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Profil")
        .confirmationDialog("Retirer l’administration ?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Retirer", role: .destructive) {
                if let admin { model.remove(admin) }
                dismiss()
            }
            Button("Annuler", role: .cancel) {}
        }
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
    }
}
// MARK: - One report, and the agent

private struct LAMStaffReportDetailScreen: View {
    @ObservedObject var model: LAMStaffModel
    let report: LAMStaffReport
    @AppStorage("lam.staff.agent") private var agent = "chatgpt"
    @State private var detail: LAMStaffReportDetail?
    @State private var loading = true
    @State private var asking = false
    @State private var reply: String?
    @State private var chooseAgent = false
    @State private var enlarged: UIImage?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    private var agentName: String { agent == "claude" ? "Claude" : "ChatGPT" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if let detail {
                    if !detail.images.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(detail.images.enumerated()), id: \.offset) { index, image in
                                    Button { enlarged = image } label: {
                                        Image(uiImage: image).resizable().scaledToFit()
                                            .frame(height: 320)
                                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Agrandir la capture \(index + 1)")
                                }
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        if report.trusted {
                            Text("Créateur").font(.caption.weight(.bold)).foregroundColor(Color(red: 0.11, green: 0.07, blue: 0))
                                .padding(.horizontal, 8).padding(.vertical, 3).background(LAMStaffLook.gold, in: Capsule())
                        }
                        Text(LAMStaffLook.day(report.created_at), style: .relative).font(.footnote).foregroundColor(.secondary)
                    }
                    Text(detail.description.isEmpty ? "Capture jointe, sans description." : detail.description)
                        .font(.body)
                        .textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 4) {
                        if !detail.reporter.isEmpty { Label(detail.reporter, systemImage: "person") }
                        Label("\(detail.model) · LAM \(detail.build)", systemImage: "iphone")
                        Label("Installation \(LAMStaffLook.shortID(report.device))", systemImage: "number")
                    }
                    .font(.footnote).foregroundColor(.secondary)
                    if let reply {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Réponse de \(agentName)", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                            Text(reply).font(.callout).textSelection(.enabled)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LAMStaffLook.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                } else {
                    Text("Le contenu de ce signalement n’est plus disponible ici (gardé 14 jours). Il reste dans #bugs-lam.")
                        .foregroundColor(.secondary)
                }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            if detail != nil {
                VStack(spacing: 6) {
                    Button { send() } label: {
                        VStack(spacing: 2) {
                            Text(asking ? "Envoi à \(agentName)…" : "Envoyer à l’agent").font(.headline)
                            Text("\(agentName) · envoi direct par le serveur").font(.caption)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundColor(.white)
                        .background(Color(red: 0.75, green: 0.35, blue: 0.95), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(asking)
                    Button("Changer d’agent") { chooseAgent = true }.font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
                .background(.ultraThinMaterial)
            }
        }
        .navigationTitle("Signalement")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if model.isSupervisor {
                    Button { confirmDelete = true } label: {
                        Image(systemName: "trash.fill").foregroundColor(.red)
                    }
                    .accessibilityLabel("Supprimer ce signalement")
                    .disabled(model.busy)
                }
            }
        }
        .alert("Voulez-vous supprimer ce signalement ?", isPresented: $confirmDelete) {
            Button("Oui", role: .destructive) {
                Task { if await model.deleteReport(report) { dismiss() } }
            }
            Button("Non", role: .cancel) {}
        } message: {
            Text("Il sera supprimé de l’app, du serveur et de Slack.")
        }
        .task {
            detail = await model.loadReport(report)
            loading = false
        }
        .sheet(isPresented: $chooseAgent) { LAMStaffAgentSheet(model: model, agent: $agent) }
        .sheet(item: Binding(get: { enlarged.map { LAMStaffImageBox(image: $0) } }, set: { if $0 == nil { enlarged = nil } })) { box in
            Image(uiImage: box.image).resizable().scaledToFit().padding().preferredColorScheme(.dark)
        }
    }

    private func send() {
        asking = true
        Task {
            reply = await model.ask(agent, about: report)
            asking = false
        }
    }
}

/// The first capture (or a text icon) of a report, loaded when the row appears; shared cache by report.
private struct LAMStaffReportThumbnail: View {
    @ObservedObject var model: LAMStaffModel
    let report: LAMStaffReport
    @State private var image: UIImage?
    @MainActor private static var cache: [String: (UIImage?, String)] = [:]

    @MainActor static func caption(for report: LAMStaffReport) -> String {
        guard let text = cache[report.id]?.1, !text.isEmpty else { return "Rapport \(LAMStaffLook.shortID(report.id))" }
        return text
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LAMStaffLook.raised)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "text.alignleft").foregroundColor(.secondary)
            }
        }
        .frame(width: 52, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
        .task(id: report.id) {
            if let cached = Self.cache[report.id] { image = cached.0; return }
            let detail = await model.loadReport(report)
            Self.cache[report.id] = (detail?.images.first, detail?.description ?? "")
            image = detail?.images.first
            model.objectWillChange.send()
        }
    }
}

private struct LAMStaffImageBox: Identifiable {
    let image: UIImage
    var id: ObjectIdentifier { ObjectIdentifier(image) }
}

private struct LAMStaffAgentSheet: View {
    @ObservedObject var model: LAMStaffModel
    @Binding var agent: String
    @Environment(\.dismiss) private var dismiss
    @State private var available: (chatgpt: Bool, claude: Bool)?

    var body: some View {
        NavigationView {
            List {
                Section(footer: Text("Le serveur envoie seulement le texte du signalement et une capture, sans historique, pour consommer peu de crédits. La clé de l’agent reste sur le serveur, jamais sur l’iPhone.")) {
                    option("chatgpt", "ChatGPT", "Agent OpenAI", Color(red: 0.06, green: 0.64, blue: 0.5), available?.chatgpt)
                    option("claude", "Claude", "Anthropic", Color(red: 0.79, green: 0.39, blue: 0.26), available?.claude)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Connexion à un agent IA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } } }
            .task { available = await model.agentsAvailable() }
        }
        .preferredColorScheme(.dark)
    }

    private func option(_ id: String, _ title: String, _ subtitle: String, _ tint: Color, _ ready: Bool?) -> some View {
        Button { agent = id } label: {
            HStack(spacing: 12) {
                Text(String(title.prefix(1))).font(.headline).foregroundColor(.white)
                    .frame(width: 40, height: 40).background(tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(ready == nil ? subtitle : (ready == true ? "\(subtitle) · connecté" : "\(subtitle) · clé à ajouter sur le serveur"))
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: agent == id ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(agent == id ? .blue : .secondary)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(agent == id ? .isSelected : [])
    }
}
#endif
