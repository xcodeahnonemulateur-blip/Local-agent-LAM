import Foundation
import Security
import CryptoKit

/// Full pins remain the default. A 128-bit prefix is accepted only while resolving
/// an optically scanned orbital invitation, before any permanent credential exists.
private enum CertificatePinRule {
    case full(String)
    case orbitalPrefix(String)
    func accepts(_ actual: String) -> Bool {
        guard actual.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { return false }
        switch self {
        case .full(let expected):
            return expected.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil && actual == expected
        case .orbitalPrefix(let expected):
            return expected.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil && actual.hasPrefix(expected)
        }
    }
}

/// The optically approved DER identity is the trust anchor for this LAN peer.
/// Bonjour and HTTP responses can never replace an approved certificate.
private final class PinnedSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let host: String
    private let pin: CertificatePinRule
    let onUpload: (@Sendable (Double) -> Void)?
    private let fingerprintLock = NSLock()
    private var acceptedFingerprint: String?
    var verifiedFingerprint: String? {
        fingerprintLock.lock(); defer { fingerprintLock.unlock() }; return acceptedFingerprint
    }
    init(host: String, pin: CertificatePinRule, onUpload: (@Sendable (Double) -> Void)?) {
        self.host = host; self.pin = pin; self.onUpload = onUpload
        super.init()
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.previousFailureCount == 0,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == host, SarayaProtocol.isLocalIPv4(host),
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = SecTrustGetCertificateAtIndex(trust, 0) else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let actual = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        guard pin.accepts(actual) else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        // The endpoint IP can change: use the QR-approved leaf as the explicit anchor,
        // then evaluate its X.509 validity. This is never an accept-any-certificate path.
        guard SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        fingerprintLock.lock(); acceptedFingerprint = actual; fingerprintLock.unlock()
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil) // Credentials never follow a redirect, even on the LAN.
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onUpload?(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}

struct PinnedHTTPClient {
    let endpoint: URL
    let fingerprint: String

    func request<T: Decodable>(_ type: T.Type, path: String, token: String? = nil,
                               body: Data? = nil,
                               onUpload: (@Sendable (Double) -> Void)? = nil) async throws -> T {
        let (response, _) = try await perform(type, path: path, token: token, body: body,
                                            pin: .full(fingerprint), onUpload: onUpload)
        return response
    }

    /// Resolves the compact optical payload. This is the only prefix-pin request;
    /// it cannot attach a stored device token or read any conversation data.
    static func orbitalInvitation(host: String, port: Int, certificatePrefix: String,
                                   secret: String) async throws -> PairingInvitation {
        guard certificatePrefix.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil,
              secret.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil else {
            throw SarayaBridgeError.invalidInvitation
        }
        let endpoint = try SarayaProtocol.endpoint("https://\(host):\(port)")
        struct Body: Encodable { let secret: String }
        let client = PinnedHTTPClient(endpoint: endpoint, fingerprint: "")
        let (response, actualFingerprint) = try await client.perform(PairingInvitation.self,
            path: "/v1/orbit/invitation", body: SarayaProtocol.encode(Body(secret: secret)),
            pin: .orbitalPrefix(certificatePrefix), responseLimit: 8192)
        return try validateOrbitalInvitation(response, expectedPrefix: certificatePrefix,
                                             observedFingerprint: actualFingerprint, secret: secret)
    }

    /// Kept separate so security-sensitive binding can be exercised without a camera.
    static func validateOrbitalInvitation(_ invitation: PairingInvitation, expectedPrefix: String,
                                          observedFingerprint: String, secret: String,
                                          now: Date = Date()) throws -> PairingInvitation {
        guard expectedPrefix.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil,
              observedFingerprint.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              observedFingerprint.hasPrefix(expectedPrefix),
              invitation.certificateSha256 == observedFingerprint,
              invitation.secret == secret else { throw SarayaBridgeError.invalidCertificate }
        let data = try SarayaProtocol.encode(invitation)
        return try PairingInvitation.parse(String(decoding: data, as: UTF8.self), now: now)
    }

    /// Bind the temporary invitation to the exact certificate and discovery ID
    /// that passed the six-ring challenge, not just the optical certificate prefix.
    static func validateSixRingIdentity(_ invitation: PairingInvitation, desktopID: String,
                                        fingerprint: String) throws -> PairingInvitation {
        guard let id = UUID(uuidString: desktopID), UUID(uuidString: invitation.desktopId) == id,
              invitation.certificateSha256 == fingerprint else {
            throw SarayaBridgeError.invalidCertificate
        }
        return invitation
    }

    private func perform<T: Decodable>(_ type: T.Type, path: String, token: String? = nil,
                                      body: Data? = nil, pin: CertificatePinRule,
                                      responseLimit: Int = SarayaProtocol.maxBytes,
                                      onUpload: (@Sendable (Double) -> Void)? = nil) async throws -> (T, String) {
        let checked = try SarayaProtocol.endpoint(endpoint.absoluteString)
        guard path.hasPrefix("/v1/"), !path.contains(".."), let host = checked.host else {
            throw SarayaBridgeError.invalidEndpoint
        }
        if let body, body.count > SarayaProtocol.maxBytes { throw SarayaBridgeError.tooLarge }
        let delegate = PinnedSessionDelegate(host: host, pin: pin, onUpload: onUpload)
        let config = URLSessionConfiguration.ephemeral
        // Require modern forward-secret transport; never downgrade to plaintext.
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 30
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 1
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let url = checked.appendingPathComponent(String(path.dropFirst()))
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let result: (Data, URLResponse)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            result = try await session.upload(for: request, from: body)
        } else { result = try await session.data(for: request) }
        let (data, response) = result
        guard data.count <= responseLimit, let actualFingerprint = delegate.verifiedFingerprint,
              let http = response as? HTTPURLResponse,
              http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("application/json") == true else {
            throw SarayaBridgeError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let error = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw SarayaBridgeError.server(error ?? "La requête locale a échoué (\(http.statusCode)).")
        }
        do { return (try JSONDecoder().decode(T.self, from: data), actualFingerprint) }
        catch { throw SarayaBridgeError.invalidResponse }
    }
}
