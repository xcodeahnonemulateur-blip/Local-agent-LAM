import Foundation
import SwiftUI
import UIKit
import CryptoKit

@MainActor
public final class SarayaConnectionModel: ObservableObject {
    @Published public private(set) var desktops: [TrustedDesktop] = []
    @Published public private(set) var invitation: PairingInvitation?
    @Published public private(set) var status = "Aucun ordinateur associé"
    @Published public private(set) var online = false
    @Published public private(set) var busy = false
    @Published public private(set) var progress: Double = 0
    @Published public private(set) var pendingRequest: SyncRequest?
    @Published public var error: String?
    private let adapter: any SarayaSyncAdapter
    private let keychain = BridgeKeychain()
    private let discovery = LocalDiscovery()
    private var discoveredEndpoints: [String: [String]] = [:]
    private var activeEndpoint: URL?
    private var activeDesktopID: String?
    private var pendingDesktopID: String?
    private var handledRequests = Set<String>()
    private var polling: Task<Void, Never>?
    private var loaded = false
    private var roundScanID: UUID?

    public init(adapter: any SarayaSyncAdapter) { self.adapter = adapter }

    /// Keep this model at app lifetime. Call start while the iPhone app is active and stop on background.
    public func start() {
        guard polling == nil else { return }
        do { try loadKnownDesktops() }
        catch { self.error = error.localizedDescription; return }
        discovery.onEndpoints = { [weak self] endpoints in self?.discoveredEndpoints = endpoints }
        discovery.start()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.busy { await self.refresh() }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }
    private func loadKnownDesktops() throws {
        guard !loaded else { return }
        desktops = try keychain.load([TrustedDesktop].self, account: "desktops") ?? []
        loaded = true
    }

    public func stop() {
        roundScanID = nil
        polling?.cancel(); polling = nil; discovery.stop()
        online = false; activeEndpoint = nil; activeDesktopID = nil
    }
    public func scan(_ text: String) {
        guard !busy else { return }
        invitation = nil
        do { invitation = try PairingInvitation.parse(text); error = nil }
        catch { self.error = error.localizedDescription }
    }
    /// The two optical rings contain only a compact, temporary bootstrap payload.
    /// Resolve it under the scanned certificate pin before presenting the PC name.
    public func scanOrbital(host: String, port: Int, certificatePrefix: String, secret: String) async {
        guard !busy else { return }
        busy = true; invitation = nil; status = "Vérification du code Orbit…"; error = nil
        defer { busy = false }
        do {
            invitation = try await PinnedHTTPClient.orbitalInvitation(host: host, port: port,
                certificatePrefix: certificatePrefix, secret: secret)
            status = "Ordinateur vérifié — confirmez le jumelage"
        } catch {
            invitation = nil; status = "Le code n’a pas pu être vérifié"
            self.error = error.localizedDescription
        }
    }
    /// The deliberate scan of the six-ring code is the sole consent for this pairing.
    /// Legacy QR and pasted invitations still use their explicit confirmation path.
    func pairFromSixRingScan(_ seed: Data) async {
        guard !busy, seed.count == 12 else { return }
        let scanID = UUID()
        roundScanID = scanID
        busy = true; invitation = nil; error = nil; status = "Recherche du PC sur le réseau local…"
        defer {
            if roundScanID == scanID { roundScanID = nil }
            busy = false
        }
        do {
            try loadKnownDesktops()
            discovery.onEndpoints = { [weak self] endpoints in self?.discoveredEndpoints = endpoints }
            discovery.start()
            let verified = try await findSixRingInvitation(seed, scanID: scanID)
            try requirePairingCurrent(scanID)
            status = "Ordinateur vérifié. Connexion…"
            try await completePairing(verified, roundScan: scanID)
        } catch is CancellationError {
            return
        } catch {
            guard roundScanID == scanID else { return }
            status = "Jumelage non effectué"
            self.error = error.localizedDescription
        }
    }

    private func requirePairingCurrent(_ scanID: UUID?) throws {
        try Task.checkCancellation()
        if let scanID, roundScanID != scanID { throw CancellationError() }
    }

    private func findSixRingInvitation(_ seed: Data, scanID: UUID) async throws -> PairingInvitation {
        let secret = Data(SHA256.hash(data: seed).prefix(16)).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var tried = Set<String>()
        for _ in 0..<12 {
            try requirePairingCurrent(scanID)
            for (id, addresses) in discoveredEndpoints {
                guard let pin = discovery.pins[id] else { continue }
                for address in addresses.prefix(4) where tried.insert(address + pin).inserted {
                    try requirePairingCurrent(scanID)
                    do {
                        let endpoint = try SarayaProtocol.endpoint(address)
                        let client = PinnedHTTPClient(endpoint: endpoint, fingerprint: pin)
                        struct Challenge: Encodable { let challenge: String }
                        struct Proof: Decodable { let proof: String }
                        let nonce = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
                        let response = try await client.request(Proof.self, path: "/v1/apple/proof",
                            body: SarayaProtocol.encode(Challenge(challenge: nonce)))
                        try requirePairingCurrent(scanID)
                        let message = Data(("saraya-apple-v1:" + pin + ":" + nonce).utf8)
                        let expected = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: seed))
                            .map { String(format: "%02x", $0) }.joined()
                        guard response.proof == expected, let host = endpoint.host, let port = endpoint.port else { continue }
                        let verified = try await PinnedHTTPClient.orbitalInvitation(host: host, port: port,
                            certificatePrefix: String(pin.prefix(32)), secret: secret)
                        try requirePairingCurrent(scanID)
                        return try PinnedHTTPClient.validateSixRingIdentity(verified, desktopID: id, fingerprint: pin)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch { continue }
                }
            }
            try await Task.sleep(nanoseconds: 450_000_000)
        }
        throw SarayaBridgeError.server("Aucun ordinateur n’a validé ce code. Vérifiez le Wi-Fi et l’autorisation Réseau local, puis scannez le nouveau code.")
    }
    public func cancelPairing() { invitation = nil }

    /// Only for the legacy, manually confirmed invitations.
    public func confirmPairing() async {
        guard !busy, let invitation else { return }
        busy = true; defer { busy = false }
        do { try await completePairing(invitation) }
        catch { self.error = error.localizedDescription }
    }

    private func completePairing(_ invitation: PairingInvitation, roundScan: UUID? = nil) async throws {
        try requirePairingCurrent(roundScan)
        try loadKnownDesktops()
        guard let expiry = SarayaProtocol.date(invitation.expiresAt), expiry > Date() else {
            throw SarayaBridgeError.expiredInvitation
        }
        let deviceID = try keychain.deviceID()
        struct Body: Encodable { let secret: String; let deviceId: String; let name: String }
        let body = try SarayaProtocol.encode(Body(secret: invitation.secret, deviceId: deviceID, name: UIDevice.current.name))
        var lastError: Error = SarayaBridgeError.noDesktop
        for candidate in invitation.endpoints {
            try requirePairingCurrent(roundScan)
            do {
                let endpoint = try SarayaProtocol.endpoint(candidate)
                let client = PinnedHTTPClient(endpoint: endpoint, fingerprint: invitation.certificateSha256)
                if let known = desktops.first(where: { $0.id == invitation.desktopId }) {
                    guard known.certificateSha256 == invitation.certificateSha256 else {
                        throw SarayaBridgeError.server("L’empreinte du PC a changé. Révoquez l’ancien jumelage sur les deux appareils avant de l’associer à nouveau.")
                    }
                    // Rescanning after a DHCP address change refreshes the address only.
                    // It never overwrites trust or creates a second pairing for the same phone.
                    let response = try await client.request(StatusResponse.self, path: "/v1/status", token: known.token)
                    try requirePairingCurrent(roundScan)
                    guard response.desktopId == known.id, response.protocolVersion == 1 else { throw SarayaBridgeError.invalidResponse }
                    var next = desktops
                    if let index = next.firstIndex(where: { $0.id == known.id }) { next[index].endpoints = invitation.endpoints }
                    try keychain.save(next, account: "desktops"); desktops = next
                    self.invitation = nil; activeEndpoint = endpoint; activeDesktopID = known.id
                    online = true; status = "Reconnecté à \(known.name)"; error = nil; start(); return
                }
                guard expiry > Date() else { throw SarayaBridgeError.expiredInvitation }
                let response = try await client.request(PairResponse.self, path: "/v1/pair", body: body)
                try requirePairingCurrent(roundScan)
                guard response.protocolVersion == 1, response.desktopId == invitation.desktopId,
                      response.token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else {
                    throw SarayaBridgeError.invalidResponse
                }
                let desktop = TrustedDesktop(id: response.desktopId, name: response.name,
                    endpoints: invitation.endpoints, certificateSha256: invitation.certificateSha256, token: response.token)
                let next = desktops.filter { $0.id != desktop.id } + [desktop]
                try keychain.save(next, account: "desktops")
                desktops = next; self.invitation = nil; activeDesktopID = desktop.id; activeEndpoint = endpoint
                online = true; status = "Connecté à \(desktop.name)"; error = nil
                start(); return
            } catch is CancellationError {
                throw CancellationError()
            } catch { lastError = error }
        }
        throw lastError
    }
    public func refresh() async {
        guard !busy else { return }
        guard !desktops.isEmpty else { status = "Aucun ordinateur associé"; online = false; return }
        for desktop in desktops {
            let candidates = ([activeDesktopID == desktop.id ? activeEndpoint?.absoluteString : nil].compactMap { $0 }
                + (discoveredEndpoints[desktop.id] ?? []) + desktop.endpoints).reduce(into: [String]()) { result, item in
                    if !result.contains(item) { result.append(item) }
                }
            for candidate in candidates.prefix(12) {
                if Task.isCancelled { return }
                do {
                    let endpoint = try SarayaProtocol.endpoint(candidate)
                    let client = PinnedHTTPClient(endpoint: endpoint, fingerprint: desktop.certificateSha256)
                    let response = try await client.request(StatusResponse.self, path: "/v1/status", token: desktop.token)
                    guard !busy, !Task.isCancelled else { return }
                    guard response.protocolVersion == 1, response.desktopId == desktop.id else { continue }
                    online = true; activeEndpoint = endpoint; activeDesktopID = desktop.id
                    status = "Connecté à \(desktop.name)"
                    // Persist a newly authenticated address, so the QR remains only a fallback after DHCP changes.
                    if !desktop.endpoints.contains(candidate), let index = desktops.firstIndex(where: { $0.id == desktop.id }) {
                        var next = desktops; next[index].endpoints = [candidate] + Array(desktop.endpoints.prefix(8))
                        try keychain.save(next, account: "desktops"); desktops = next
                    }
                    if let request = response.pendingSync, !handledRequests.contains(request.requestId),
                       let expiry = SarayaProtocol.date(request.expiresAt), expiry > Date() {
                        pendingDesktopID = desktop.id; pendingRequest = request
                    }
                    return
                } catch { continue }
            }
        }
        guard !busy, !Task.isCancelled else { return }
        online = false; activeEndpoint = nil; activeDesktopID = nil
        status = "Ordinateur indisponible — vos données restent sur l’iPhone"
    }

    public func respondToSync(accepted: Bool) async {
        guard !busy, let pending = pendingRequest, let desktopID = pendingDesktopID,
              let desktop = desktops.first(where: { $0.id == desktopID }),
              activeDesktopID == desktopID, let endpoint = activeEndpoint else { return }
        handledRequests.insert(pending.requestId); pendingRequest = nil; pendingDesktopID = nil
        busy = true; progress = 0; defer { busy = false }
        var transferAttempted = false
        do {
            guard let expiry = SarayaProtocol.date(pending.expiresAt), expiry > Date() else {
                throw SarayaBridgeError.server("La demande a expiré. Relancez-la sur le PC.")
            }
            struct Consent: Encodable { let requestId: String; let accepted: Bool }
            let client = PinnedHTTPClient(endpoint: endpoint, fingerprint: desktop.certificateSha256)
            let consent = try await client.request(ConsentResponse.self, path: "/v1/sync/consent", token: desktop.token,
                body: SarayaProtocol.encode(Consent(requestId: pending.requestId, accepted: accepted)))
            guard consent.requestId == pending.requestId, consent.accepted == accepted else { throw SarayaBridgeError.invalidResponse }
            guard accepted else { status = "Synchronisation refusée"; return }
            // No export is requested from the adapter until the iPhone user has explicitly accepted.
            status = "Préparation des données…"; progress = 0.1
            let payload = try await adapter.exportPayload()
            try SarayaFileSyncStore.validate(payload)
            struct Body: Encodable { let requestId: String; let payload: SyncPayload }
            let bytes = try SarayaProtocol.encode(Body(requestId: pending.requestId, payload: payload))
            status = "Transfert chiffré…"
            transferAttempted = true
            let response = try await client.request(SyncResponse.self, path: "/v1/sync", token: desktop.token, body: bytes,
                onUpload: { [weak self] amount in Task { @MainActor in self?.progress = 0.15 + amount * 0.5 } })
            guard response.requestId == pending.requestId else { throw SarayaBridgeError.invalidResponse }
            try SarayaFileSyncStore.validate(response.payload)
            progress = 0.8; status = "Sauvegarde et fusion sur l’iPhone…"
            try await adapter.createBackup()
            let report = try await adapter.mergePayload(response.payload)
            progress = 1
            status = "Synchronisation terminée · \(report.added) ajout(s), \(report.updated) mise(s) à jour, \(report.conflicts) conflit(s) conservé(s)"
            error = nil
        } catch {
            // If preparation failed before transfer, release the accepted request immediately.
            // After a consumed transfer the server returns 409, which is safe to ignore here.
            struct Cancel: Encodable { let requestId: String; let accepted = false }
            let cleanup = PinnedHTTPClient(endpoint: endpoint, fingerprint: desktop.certificateSha256)
            if let body = try? SarayaProtocol.encode(Cancel(requestId: pending.requestId)) {
                _ = try? await cleanup.request(ConsentResponse.self, path: "/v1/sync/consent", token: desktop.token, body: body)
            }
            progress = 0; status = "La synchronisation n’a pas pu se terminer"
            self.error = error.localizedDescription + (transferAttempted
                ? " Le PC peut avoir déjà reçu vos données ; relancez une synchronisation pour converger sans duplication."
                : " Aucune donnée n’a été transférée ; relancez la demande sur le PC après correction.")
        }
    }
    public func forgetDesktop(_ id: String) {
        do {
            let next = desktops.filter { $0.id != id }
            try keychain.save(next, account: "desktops"); desktops = next
            if activeDesktopID == id { online = false; activeDesktopID = nil; activeEndpoint = nil }
            status = "Association oubliée sur cet iPhone. Révoquez aussi l’appareil sur le PC."
        } catch { self.error = error.localizedDescription }
    }
}
