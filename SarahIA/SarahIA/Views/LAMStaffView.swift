#if os(iOS) && LAM_STAFF_PILOT
import AuthenticationServices
import Foundation
import SwiftUI

@MainActor enum LAMStaffPilot {
    private static let expectedEndpoint = "https://lam-bug-relay.yoelcohen069.workers.dev"
    private static var visibleScreens = 0
    private static var lastDismissal: TimeInterval?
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
}

private final class LAMStaffNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct LAMStaffJSON: Decodable {
    let code: String
    let nonce: String?
    let reference: String?
    let pending_proof: String?
    let session: String?
    let reports: [LAMStaffReport]?
}

private struct LAMStaffReport: Decodable, Identifiable {
    let id: String
    let device: String
    let created_at: Int
    let blocked: Bool
}

@MainActor private final class LAMStaffModel: ObservableObject {
    @Published var nonce: String?
    @Published var reference: String?
    @Published var reports: [LAMStaffReport] = []
    @Published var authenticated = false
    @Published var loading = false
    @Published var status: LocalizedStringKey?

    private var pendingProof: String?
    private var sessionToken: String?
    private var generation = UUID()
    private var request: Task<Void, Never>?
    private let delegate = LAMStaffNoRedirect()
    private var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    private func send(_ path: String, data: [String: Any] = [:], bearer: String? = nil) async throws -> LAMStaffJSON {
        guard let endpoint = LAMStaffPilot.endpoint else { throw URLError(.unsupportedURL) }
        let url = endpoint.appendingPathComponent("v1").appendingPathComponent("staff").appendingPathComponent(path)
        var post = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { post.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        post.httpBody = try JSONSerialization.data(withJSONObject: data)
        let client = session
        defer { client.finishTasksAndInvalidate() }
        let (stream, response) = try await client.bytes(for: post)
        guard let http = response as? HTTPURLResponse, http.url == url,
              ![301,302,303,307,308].contains(http.statusCode),
              http.mimeType == "application/json" else { throw URLError(.badServerResponse) }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < 32_768 else { throw URLError(.dataLengthExceedsMaximum) }
            bytes.append(byte)
        }
        return try JSONDecoder().decode(LAMStaffJSON.self, from: bytes)
    }

    private func run(_ op: @escaping @MainActor (UUID) async throws -> Void) {
        guard !loading else { return }
        let id = generation
        loading = true
        status = nil
        request = Task {
            defer { if generation == id { loading = false; request = nil } }
            do { try await op(id) }
            catch { if generation == id { status = "Connexion au serveur Staff impossible. Réessaie." } }
        }
    }

    func prepare() {
        guard nonce == nil, !authenticated, reference == nil else { return }
        run { id in
            let reply = try await self.send("challenge")
            guard self.generation == id else { return }
            if reply.code == "challenge", let nonce = reply.nonce, nonce.count == 64 { self.nonce = nonce }
            else { self.status = "Staff n’est pas disponible pour le moment." }
        }
    }

    func complete(_ result: Result<ASAuthorization, Error>) {
        guard let nonce else { return }
        self.nonce = nil
        guard case let .success(authorization) = result,
              let credentials = authorization.credential as? ASAuthorizationAppleIDCredential,
              let bytes = credentials.identityToken, let token = String(data: bytes, encoding: .utf8) else {
            prepare()
            return
        }
        run { id in
            let reply = try await self.send("sign-in", data: ["nonce": nonce, "identity_token": token])
            guard self.generation == id else { return }
            try await self.apply(reply, id: id)
        }
    }

    func activate() {
        guard let proof = pendingProof else { return }
        run { id in
            let reply = try await self.send("activate", data: ["pending_proof": proof])
            guard self.generation == id else { return }
            try await self.apply(reply, id: id)
        }
    }

    private func apply(_ reply: LAMStaffJSON, id: UUID) async throws {
        if reply.code == "authorized", let token = reply.session, token.count == 64 {
            sessionToken = token
            authenticated = true
            pendingProof = nil
            reference = nil
            try await reload(id)
        } else if reply.code == "pending" {
            if let proof = reply.pending_proof, let ref = reply.reference, proof.count == 64, ref.count == 32 {
                pendingProof = proof
                reference = ref
            }
            status = "Demande en attente de validation."
        } else {
            pendingProof = nil
            reference = nil
            status = "Ce compte Apple n’a pas accès à Staff."
        }
    }

    private func reload(_ id: UUID) async throws {
        guard let token = sessionToken else { return }
        let reply = try await send("reports", bearer: token)
        guard generation == id else { return }
        if reply.code == "reports", let list = reply.reports { reports = list }
        else if reply.code == "denied" {
            authenticated = false
            sessionToken = nil
            reports = []
            status = "Session terminée. Reconnecte-toi avec Apple."
        } else { status = "Les signalements ne sont pas disponibles pour le moment." }
    }

    func refresh() { run { try await self.reload($0) } }

    func setBlocked(_ item: LAMStaffReport) {
        guard let token = sessionToken else { return }
        run { id in
            let reply = try await self.send("block", data: ["installation": item.device, "blocked": !item.blocked], bearer: token)
            guard self.generation == id else { return }
            if reply.code != "updated" { self.status = "Le blocage n’a pas été modifié." }
            try await self.reload(id)
        }
    }

    func forget(keepPendingActivation: Bool = false) {
        let token = sessionToken
        generation = UUID()
        request?.cancel()
        request = nil
        nonce = nil
        // A pending proof has no read or moderation access. Keeping it only in
        // memory lets the owner return from sharing the reference privately.
        if !keepPendingActivation {
            pendingProof = nil
            reference = nil
        }
        sessionToken = nil
        reports = []
        status = nil
        authenticated = false
        loading = false
        if let token {
            Task { _ = try? await send("sign-out", bearer: token) }
        }
    }
}

@MainActor struct LAMStaffView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = LAMStaffModel()
    @State private var selectedReport: LAMStaffReport?

    var body: some View {
        List {
            if model.authenticated {
                Section("Signalements récents") {
                    if model.reports.isEmpty && !model.loading { Text("Aucun signalement récent.") }
                    ForEach(model.reports) { report in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(report.id).font(.footnote.monospaced())
                            Text(Date(timeIntervalSince1970: TimeInterval(report.created_at)), style: .relative)
                            Button(report.blocked ? "Débloquer cette installation" : "Bloquer cette installation") {
                                selectedReport = report
                            }
                            .disabled(model.loading)
                        }
                    }
                    Button("Actualiser") { model.refresh() }.disabled(model.loading)
                    Button("Se déconnecter") { model.forget() }
                }
            } else if let reference = model.reference {
                Section("Activation du propriétaire") {
                    Text("Partage uniquement cette référence en privé. Elle ne donne pas accès à Staff.")
                    Text(reference).font(.footnote.monospaced()).textSelection(.enabled)
                    Button("Vérifier l’activation") { model.activate() }.disabled(model.loading)
                }
            } else {
                Section("Accès réservé") {
                    if let nonce = model.nonce {
                        SignInWithAppleButton(.signIn, onRequest: { request in
                            request.requestedScopes = [.email]
                            request.nonce = nonce
                        }, onCompletion: model.complete)
                        .signInWithAppleButtonStyle(.black)
                        .frame(height: 48)
                        .disabled(model.loading)
                    } else if !model.loading {
                        Button("Préparer la connexion Apple") { model.prepare() }
                    }
                }
            }
            if model.loading { ProgressView() }
            if let status = model.status { Text(status) }
        }
        .navigationTitle("Staff")
        .onAppear { LAMStaffPilot.reportVisibility(true) }
        .task { model.prepare() }
        .onDisappear {
            model.forget()
            LAMStaffPilot.reportVisibility(false)
        }
        .onChange(of: scenePhase) { phase in if phase == .background { model.forget(keepPendingActivation: true) } }
        .confirmationDialog("Modifier les signalements de cette installation ?",
                            isPresented: Binding(get: { selectedReport != nil },
                                                 set: { if !$0 { selectedReport = nil } }),
                            titleVisibility: .visible,
                            presenting: selectedReport) { report in
            Button(report.blocked ? "Débloquer" : "Bloquer", role: report.blocked ? nil : .destructive) {
                model.setBlocked(report)
            }
        }
    }
}
#endif
