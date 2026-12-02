import Foundation

public enum SarayaBridgeError: LocalizedError {
    case invalidInvitation, expiredInvitation, invalidEndpoint, invalidCertificate
    case invalidResponse, unsupportedVersion, tooLarge, server(String), noDesktop

    public var errorDescription: String? {
        switch self {
        case .invalidInvitation: return "Ce code ne contient pas une invitation Saraya valide."
        case .expiredInvitation: return "Le code a expiré. Scannez la nouvelle invitation affichée sur l’ordinateur."
        case .invalidEndpoint: return "Seule une adresse HTTPS IPv4 du réseau local est autorisée."
        case .invalidCertificate: return "L’identité chiffrée de cet ordinateur n’est pas celle approuvée."
        case .invalidResponse: return "L’ordinateur a envoyé une réponse invalide."
        case .unsupportedVersion: return "Cette version du protocole Saraya n’est pas prise en charge."
        case .tooLarge: return "Le transfert dépasse la limite de 16 Mio."
        case .server(let message): return message
        case .noDesktop: return "Ordinateur indisponible. Ouvrez Saraya sur le même réseau Wi-Fi."
        }
    }
}

public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

public struct SyncRecord: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case conversation, message, project, attachment, preference }
    public var id: String
    public var kind: Kind
    public var version: Int
    public var updatedAt: String
    public var origin: String
    public var deleted: Bool
    public var data: [String: JSONValue]

    public init(id: String, kind: Kind, version: Int, updatedAt: String, origin: String,
                deleted: Bool = false, data: [String: JSONValue]) {
        self.id = id; self.kind = kind; self.version = version; self.updatedAt = updatedAt
        self.origin = origin; self.deleted = deleted; self.data = data
    }
}

public struct SyncPayload: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var records: [SyncRecord]
    public init(records: [SyncRecord]) { self.records = records }
}

public struct MergeReport: Codable, Equatable, Sendable {
    public var added = 0
    public var updated = 0
    public var ignored = 0
    public var conflicts = 0
    public init() {}
}

public struct PairingInvitation: Codable, Sendable {
    public let `protocol`: String
    public let version: Int
    public let desktopId: String
    public let name: String
    public let endpoints: [String]
    public let certificateSha256: String
    public let secret: String
    public let expiresAt: String

    public static func parse(_ text: String, now: Date = Date()) throws -> PairingInvitation {
        guard let bytes = text.data(using: .utf8), bytes.count <= 8192,
              let invitation = try? JSONDecoder().decode(Self.self, from: bytes),
              invitation.protocol == "saraya-pair", invitation.version == 1,
              UUID(uuidString: invitation.desktopId) != nil,
              !invitation.name.isEmpty, invitation.name.count <= 120,
              invitation.certificateSha256.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              invitation.secret.range(of: "^(?:[A-Za-z0-9_-]{22}|[A-Za-z0-9_-]{43})$", options: .regularExpression) != nil,
              !invitation.endpoints.isEmpty, invitation.endpoints.count <= 9 else {
            throw SarayaBridgeError.invalidInvitation
        }
        guard let expiry = SarayaProtocol.date(invitation.expiresAt), expiry > now,
              expiry.timeIntervalSince(now) <= 300 else { throw SarayaBridgeError.expiredInvitation }
        _ = try invitation.endpoints.map { try SarayaProtocol.endpoint($0) }
        return invitation
    }
}

public struct TrustedDesktop: Codable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var endpoints: [String]
    public let certificateSha256: String
    // Stored only in the app-specific Keychain item. Never included in sync payloads.
    let token: String
}

struct PairResponse: Decodable { let desktopId: String; let name: String; let token: String; let protocolVersion: Int }
public struct SyncRequest: Decodable, Identifiable, Sendable {
    public let requestId: String
    public let expiresAt: String
    public var id: String { requestId }
}
struct StatusResponse: Decodable { let desktopId: String; let name: String; let protocolVersion: Int; let pendingSync: SyncRequest? }
struct ConsentResponse: Decodable { let requestId: String; let accepted: Bool }
struct SyncResponse: Decodable { let requestId: String; let report: MergeReport; let payload: SyncPayload }

public enum SarayaProtocol {
    public static let maxBytes = 16 * 1024 * 1024
    public static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    public static func endpoint(_ value: String) throws -> URL {
        guard let parts = URLComponents(string: value), parts.scheme == "https",
              let host = parts.host, let port = parts.port, (1...65535).contains(port),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", isLocalIPv4(host), let url = parts.url else {
            throw SarayaBridgeError.invalidEndpoint
        }
        return url
    }
    public static func isLocalIPv4(_ value: String) -> Bool {
        let pieces = value.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 4, pieces.allSatisfy({ part in
                  !part.isEmpty && part.utf8.count <= 3 &&
                  part.utf8.allSatisfy { (48...57).contains($0) } &&
                  (part.count == 1 || part.first != "0")
              }),
              pieces.allSatisfy({ Int($0).map { (0...255).contains($0) } == true }) else { return false }
        let a = pieces.compactMap { Int($0) }
        return a[0] == 10 || a[0] == 127 || (a[0] == 192 && a[1] == 168) ||
            (a[0] == 172 && (16...31).contains(a[1])) || (a[0] == 169 && a[1] == 254)
    }
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}

/// Implement this adapter against the existing iOS repository once it is available.
/// Import must be transactional, validate records, preserve tombstones and keep losing conflicts.
public protocol SarayaSyncAdapter: Sendable {
    func exportPayload() async throws -> SyncPayload
    func createBackup() async throws
    func mergePayload(_ payload: SyncPayload) async throws -> MergeReport
}
