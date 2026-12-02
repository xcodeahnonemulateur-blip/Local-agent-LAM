import Foundation
import CryptoKit

/// Functional file-backed adapter for a standalone bridge or a migration staging area.
/// Existing Saraya apps should instead implement SarayaSyncAdapter against their own database.
public actor SarayaFileSyncStore: SarayaSyncAdapter {
    private struct Conflict: Codable { let recordedAt: String; let local: SyncRecord; let incoming: SyncRecord }
    private struct Snapshot: Codable { var records: [SyncRecord] = []; var conflicts: [Conflict] = [] }
    private let directory: URL
    private let file: URL
    private var snapshot: Snapshot

    public init(directory: URL) throws {
        let stateFile = directory.appendingPathComponent("records.json")
        self.directory = directory
        self.file = stateFile
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: stateFile.path) {
            self.snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: stateFile))
            try Self.validate(SyncPayload(records: snapshot.records))
        } else { self.snapshot = Snapshot() }
    }
    public func exportPayload() throws -> SyncPayload { SyncPayload(records: snapshot.records) }
    public func records() -> [SyncRecord] { snapshot.records.filter { !$0.deleted } }
    public func conflictCount() -> Int { snapshot.conflicts.count }

    /// Map native iOS models to the wire shape and call this when a native entity changes.
    public func upsert(id: String, kind: SyncRecord.Kind, data: [String: JSONValue], origin: String,
                       deleted: Bool = false) throws {
        let previous = snapshot.records.first { $0.id == id }
        guard previous == nil || previous?.kind == kind else { throw SarayaBridgeError.server("Collision de type de donnée.") }
        let record = SyncRecord(id: id, kind: kind, version: (previous?.version ?? 0) + 1,
            updatedAt: Self.timestamp(), origin: origin, deleted: deleted, data: data)
        var payload = SyncPayload(records: snapshot.records.filter { $0.id != id } + [record])
        payload.records.sort { $0.id < $1.id }
        try Self.validate(payload)
        var next = snapshot; next.records = payload.records
        try persist(next); snapshot = next
    }
    public func createBackup() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let backups = directory.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let name = Self.timestamp().replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString + ".json"
        try Data(contentsOf: file).write(to: backups.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        let files = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for old in files.prefix(max(0, files.count - 10)) { try FileManager.default.removeItem(at: old) }
    }
    public func mergePayload(_ payload: SyncPayload) throws -> MergeReport {
        try Self.validate(payload)
        var records = Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.id, $0) })
        let incoming = Dictionary(uniqueKeysWithValues: payload.records.map { ($0.id, $0) })
        for record in payload.records {
            if let local = records[record.id], local.kind != record.kind {
                throw SarayaBridgeError.server("Collision de type : transfert rejeté.")
            }
            if record.kind == .message, let parentID = record.data["conversationId"]?.string,
               (incoming[parentID] ?? records[parentID])?.kind != .conversation {
                throw SarayaBridgeError.server("Message sans conversation : transfert rejeté.")
            }
        }
        try createBackup()
        var next = snapshot; var report = MergeReport()
        for record in payload.records {
            guard let local = records[record.id] else { records[record.id] = record; report.added += 1; continue }
            let order = Self.compare(record, local)
            if order == 0 { report.ignored += 1; continue }
            next.conflicts.append(Conflict(recordedAt: Self.timestamp(), local: local, incoming: record))
            report.conflicts += 1
            if order > 0 { records[record.id] = record; report.updated += 1 }
            else { report.ignored += 1 }
        }
        next.records = records.values.sorted { $0.id < $1.id }
        // Single atomic document contains records and conflicts, so a failed write cannot split them.
        try persist(next); snapshot = next
        return report
    }
    private func persist(_ value: Snapshot) throws {
        try SarayaProtocol.encode(value).write(to: file, options: [.atomic, .completeFileProtection])
    }
    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
    public static func compare(_ a: SyncRecord, _ b: SyncRecord) -> Int {
        if a.version != b.version { return a.version > b.version ? 1 : -1 }
        let aTime = SarayaProtocol.date(a.updatedAt)?.timeIntervalSince1970 ?? 0
        let bTime = SarayaProtocol.date(b.updatedAt)?.timeIntervalSince1970 ?? 0
        if aTime != bTime { return aTime > bTime ? 1 : -1 }
        for (left, right) in [(a.origin, b.origin), (canonical(a), canonical(b))] {
            if left != right { return right.utf16.lexicographicallyPrecedes(left.utf16) ? 1 : -1 }
        }
        return 0
    }
    private static func canonical(_ record: SyncRecord) -> String {
        canonicalValue(.object(["id": .string(record.id), "kind": .string(record.kind.rawValue),
            "version": .number(Double(record.version)), "updatedAt": .string(record.updatedAt),
            "origin": .string(record.origin), "deleted": .bool(record.deleted), "data": .object(record.data)]))
    }
    private static func quote(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5c: out += "\\\\"
            case 8: out += "\\b"
            case 9: out += "\\t"
            case 10: out += "\\n"
            case 12: out += "\\f"
            case 13: out += "\\r"
            case 0..<0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
    private static func canonicalValue(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let v): return v ? "true" : "false"
        case .string(let v): return quote(v)
        case .number(let v): return v == v.rounded() && abs(v) <= 9_007_199_254_740_991 ? String(Int64(v)) : String(v)
        case .array(let v): return "[" + v.map(canonicalValue).joined(separator: ",") + "]"
        case .object(let v): return "{" + v.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            .map { quote($0) + ":" + canonicalValue(v[$0]!) }.joined(separator: ",") + "}"
        }
    }
    public static func validate(_ payload: SyncPayload) throws {
        guard payload.schemaVersion == 1 else { throw SarayaBridgeError.unsupportedVersion }
        guard payload.records.count <= 20_000,
              try SarayaProtocol.encode(payload).count <= SarayaProtocol.maxBytes else { throw SarayaBridgeError.tooLarge }
        var ids = Set<String>()
        let agents = Set(["sarah", "tom", "ethel", "raphael", "yohan", "nathan"])
        for record in payload.records {
            guard UUID(uuidString: record.id) != nil, UUID(uuidString: record.origin) != nil,
                  record.version > 0, record.version < 9_007_199_254_740_991,
                  validDate(record.updatedAt), ids.insert(record.id).inserted else {
                throw SarayaBridgeError.invalidResponse
            }
            let d = record.data
            let preferenceID = "00000000-0000-4000-8000-000000000001"
            guard (record.kind == .preference) == (record.id.lowercased() == preferenceID) else {
                throw SarayaBridgeError.invalidResponse
            }
            switch record.kind {
            case .conversation:
                try keys(d, required: ["title", "agentId", "projectId", "createdAt"])
                guard validString(d["title"], max: 180), agents.contains(d["agentId"]?.string ?? ""),
                      d["projectId"] == .null || UUID(uuidString: d["projectId"]?.string ?? "") != nil,
                      validDate(d["createdAt"]?.string ?? "") else { throw SarayaBridgeError.invalidResponse }
            case .message:
                try keys(d, required: ["conversationId", "role", "content", "createdAt", "attachments"], optional: ["status"])
                guard UUID(uuidString: d["conversationId"]?.string ?? "") != nil,
                      ["user", "assistant"].contains(d["role"]?.string ?? ""),
                      validString(d["content"], min: 0, max: 500_000), validDate(d["createdAt"]?.string ?? ""),
                      let attachments = d["attachments"]?.array, attachments.count <= 10,
                      d["status"] == nil || ["complete", "interrupted", "error"].contains(d["status"]?.string ?? "") else {
                    throw SarayaBridgeError.invalidResponse
                }
                for attachment in attachments {
                    guard let object = attachment.object else { throw SarayaBridgeError.invalidResponse }
                    try validateAttachment(object)
                }
            case .project:
                try keys(d, required: ["name", "color"])
                guard validString(d["name"], max: 100),
                      d["color"]?.string?.range(of: "^#[a-fA-F0-9]{6}$", options: .regularExpression) != nil else {
                    throw SarayaBridgeError.invalidResponse
                }
            case .attachment:
                try validateAttachment(d)
                guard d["id"]?.string == record.id else { throw SarayaBridgeError.invalidResponse }
            case .preference:
                try keys(d, required: ["theme", "defaultAgent", "voiceEnabled"])
                guard ["dark", "light", "system"].contains(d["theme"]?.string ?? ""),
                      agents.contains(d["defaultAgent"]?.string ?? ""), d["voiceEnabled"]?.bool != nil else {
                    throw SarayaBridgeError.invalidResponse
                }
            }
        }
    }
    private static func validDate(_ value: String) -> Bool { value.hasSuffix("Z") && SarayaProtocol.date(value) != nil }
    private static func validString(_ v: JSONValue?, min: Int = 1, max: Int) -> Bool {
        guard let s = v?.string else { return false }; return (min...max).contains(s.utf16.count)
    }
    private static func keys(_ data: [String: JSONValue], required: Set<String>, optional: Set<String> = []) throws {
        guard required.isSubset(of: Set(data.keys)), Set(data.keys).isSubset(of: required.union(optional)) else {
            throw SarayaBridgeError.invalidResponse
        }
    }
    private static func validateAttachment(_ d: [String: JSONValue]) throws {
        try keys(d, required: ["id", "name", "mime", "size", "sha256"], optional: ["contentBase64"])
        guard UUID(uuidString: d["id"]?.string ?? "") != nil, validString(d["name"], max: 250),
              validString(d["mime"], min: 0, max: 120), let size = d["size"]?.number,
              size == size.rounded(), (0...Double(4 * 1024 * 1024)).contains(size),
              let sha = d["sha256"]?.string, sha.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
            throw SarayaBridgeError.invalidResponse
        }
        if let content = d["contentBase64"] {
            guard let text = content.string, text.count <= 6 * 1024 * 1024,
                  let bytes = Data(base64Encoded: text), bytes.base64EncodedString() == text,
                  bytes.count == Int(size), SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == sha else {
                throw SarayaBridgeError.invalidResponse
            }
        }
    }
}

extension JSONValue {
    var string: String? { if case .string(let v) = self { return v }; return nil }
    var number: Double? { if case .number(let v) = self { return v }; return nil }
    var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    var array: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    var object: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
}
