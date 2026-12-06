import Foundation

/// Shared by the iPhone app and its Share Extension. No network or model operation.
enum LAMShareInbox {
    static let groupID = "group.com.localagentllm.apple.inbox"
    static let imageLimit = 24 * 1024 * 1024
    static let movieLimit = 128 * 1024 * 1024
    static let maxPendingItems = 8

    enum Kind: String, Codable {
        case image, movie, webURL
    }

    struct Item: Codable, Identifiable {
        let id: UUID
        let kind: Kind
        let createdAt: Date
        let displayName: String
        let relativeFileName: String?
        let webURL: URL?
    }

    enum InboxError: LocalizedError {
        case containerUnavailable, invalidItem, fileTooLarge, inboxFull, cannotCreateFile

        var errorDescription: String? {
            switch self {
            case .containerUnavailable:
                return "L’espace local de partage n’est pas accessible."
            case .invalidItem:
                return "Ce format ne peut pas être partagé vers Local Agent."
            case .fileTooLarge:
                return "Fichier trop volumineux : 24 Mo pour une image, 128 Mo pour une vidéo."
            case .inboxFull:
                return "Ouvre Local Agent et traite les partages précédents."
            case .cannotCreateFile:
                return "Impossible d’enregistrer le fichier sur cet iPhone."
            }
        }
    }

    /// Does not delete, import, fetch or open anything from the inbox.
    static func pendingItems() throws -> [Item] {
        let manager = FileManager.default
        let root = try inboxRoot()
        guard manager.fileExists(atPath: root.path) else { return [] }
        return try completedDirectories(in: root).compactMap { directory in
            guard let id = UUID(uuidString: directory.lastPathComponent),
                  let data = try? readManifest(in: directory),
                  let item = try? decoder().decode(Item.self, from: data),
                  id == item.id, isValid(item),
                  (try? checkedAttachment(item, in: directory)) == true else { return nil }
            return item
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    /// Copy an attachment into your own storage before calling remove.
    static func attachmentURL(for item: Item) throws -> URL? {
        guard isValid(item) else { throw InboxError.invalidItem }
        guard let name = item.relativeFileName else { return nil }
        let directory = try inboxRoot().appendingPathComponent(item.id.uuidString, isDirectory: true)
        guard try isDirectory(directory), try checkedAttachment(item, in: directory) else {
            throw InboxError.invalidItem
        }
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    static func remove(_ item: Item) throws {
        let directory = try inboxRoot().appendingPathComponent(item.id.uuidString, isDirectory: true)
        try FileManager.default.removeItem(at: directory)
    }

    static func enqueueWebURL(_ url: URL, displayName: String?) throws {
        guard allowedWebURL(url) else { throw InboxError.invalidItem }
        let item = Item(id: UUID(), kind: .webURL, createdAt: Date(),
                        displayName: cleanName(displayName, fallback: url.host ?? "Lien web"),
                        relativeFileName: nil, webURL: url)
        try enqueue(item, source: nil)
    }

    static func enqueueAttachment(_ source: URL, kind: Kind, preferredExtension: String?, displayName: String?) throws {
        guard source.isFileURL, let limit = byteLimit(for: kind) else { throw InboxError.invalidItem }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let count = values.fileSize, count > 0 else { throw InboxError.invalidItem }
        guard count <= limit else { throw InboxError.fileTooLarge }
        let ext = [preferredExtension, source.pathExtension].compactMap { $0?.lowercased() }
            .first(where: isSafeExtension) ?? ""
        let item = Item(id: UUID(), kind: kind, createdAt: Date(),
                        displayName: cleanName(displayName, fallback: kind == .image ? "Image" : "Vidéo"),
                        relativeFileName: ext.isEmpty ? "attachment" : "attachment." + ext,
                        webURL: nil)
        try enqueue(item, source: source)
    }

    private static func enqueue(_ item: Item, source: URL?) throws {
        guard isValid(item) else { throw InboxError.invalidItem }
        let manager = FileManager.default
        let root = try inboxRoot()
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard try completedDirectories(in: root).count < maxPendingItems else { throw InboxError.inboxFull }

        let staging = root.appendingPathComponent(".staging-" + item.id.uuidString, isDirectory: true)
        let final = root.appendingPathComponent(item.id.uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }

        if let source, let name = item.relativeFileName, let limit = byteLimit(for: item.kind) {
            try copyBounded(source, to: staging.appendingPathComponent(name), limit: limit)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(item)
        try data.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
        // Same-volume rename publishes the completed item as one directory.
        try manager.moveItem(at: staging, to: final)
    }

    private static func copyBounded(_ source: URL, to destination: URL, limit: Int) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw InboxError.cannotCreateFile
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var written = 0
        while let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty {
            guard chunk.count <= limit - written else { throw InboxError.fileTooLarge }
            try output.write(contentsOf: chunk)
            written += chunk.count
        }
        guard written > 0 else { throw InboxError.invalidItem }
        try output.synchronize()
    }

    private static func inboxRoot() throws -> URL {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            throw InboxError.containerUnavailable
        }
        return group.appendingPathComponent("ShareInbox", isDirectory: true)
            .appendingPathComponent("v1", isDirectory: true)
    }

    private static func completedDirectories(in root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                    options: [.skipsHiddenFiles]).filter { directory in
            UUID(uuidString: directory.lastPathComponent) != nil && (try? isDirectory(directory)) == true
        }
    }

    private static func isDirectory(_ url: URL) throws -> Bool {
        let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return attributes.isDirectory == true && attributes.isSymbolicLink != true
    }

    private static func readManifest(in directory: URL) throws -> Data {
        let url = directory.appendingPathComponent("manifest.json")
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, (1...16_384).contains(size) else { throw InboxError.invalidItem }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 16_385), data.count == size else { throw InboxError.invalidItem }
        return data
    }

    private static func checkedAttachment(_ item: Item, in directory: URL) throws -> Bool {
        guard let name = item.relativeFileName, let limit = byteLimit(for: item.kind) else {
            return item.kind == .webURL
        }
        let attributes = try directory.appendingPathComponent(name)
            .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        return attributes.isRegularFile == true && attributes.isSymbolicLink != true
            && (attributes.fileSize.map { (1...limit).contains($0) } ?? false)
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func isValid(_ item: Item) -> Bool {
        guard !item.displayName.isEmpty, item.displayName.count <= 120 else { return false }
        if item.kind == .webURL {
            return item.relativeFileName == nil && (item.webURL.map(allowedWebURL) ?? false)
        }
        guard item.webURL == nil, let name = item.relativeFileName else { return false }
        if name == "attachment" { return true }
        return name.hasPrefix("attachment.") && isSafeExtension(String(name.dropFirst("attachment.".count)))
    }

    private static func allowedWebURL(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count <= 8_192,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty else { return false }
        return parts.user == nil && parts.password == nil
    }

    private static func cleanName(_ candidate: String?, fallback: String) -> String {
        let cleaned = candidate?.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String((cleaned.isEmpty ? fallback : cleaned).prefix(120))
    }

    private static func isSafeExtension(_ value: String) -> Bool {
        (1...12).contains(value.utf8.count)
            && value.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
    }

    private static func byteLimit(for kind: Kind) -> Int? {
        switch kind {
        case .image: return imageLimit
        case .movie: return movieLimit
        case .webURL: return nil
        }
    }
}
