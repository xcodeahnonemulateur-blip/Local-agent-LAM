import Foundation

/// Données nécessaires à l'affichage d'une vidéo trouvée par Sarah.
/// Elles sont transportées dans le texte du message sous forme de balise interne,
/// afin de rester compatibles avec les anciennes conversations enregistrées.
public struct SarahYouTubeCardPayload: Equatable {
    public let videoId: String
    public let query: String
    public let title: String
    public let channel: String
    public let duration: String
    public let thumbnailURL: String

    public init(videoId: String, query: String, title: String, channel: String, duration: String, thumbnailURL: String) {
        self.videoId = videoId
        self.query = query
        self.title = title
        self.channel = channel
        self.duration = duration
        self.thumbnailURL = thumbnailURL
    }
}

/// Un lieu réel résolu par MapKit et conservé avec le message.
public struct SarahPlaceCardPayload: Codable, Equatable {
    public let name: String
    public let address: String
    public let latitude: Double
    public let longitude: Double

    public init(name: String, address: String, latitude: Double, longitude: Double) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Snapshot local d'une vraie recherche, sans cookies ni capture d'une session privée.
public struct SarahWebActivity: Codable, Equatable {
    public enum Phase: String, Codable {
        case searching, results, noResults, offline, failed

        var heading: String {
            switch self {
            case .searching: return "Recherche sur Internet…"
            case .results: return "Résultats de la recherche"
            case .noResults: return "Aucun résultat direct"
            case .offline: return "Pas de connexion Internet"
            case .failed: return "Le moteur de recherche n’a pas répondu"
            }
        }
    }

    public let query: String
    public let phase: Phase
    public let results: [WebSearchResult]
    public let searchPage: URL?

    static func pending(_ query: String, searchPage: URL? = nil) -> Self {
        Self(query: query, phase: .searching, results: [], searchPage: searchPage)
    }

    /// Ne lance pas le Web pour une question ordinaire ou une demande de création de site.
    static func explicitQuery(_ input: String) -> String? {
        let pattern = #"(?i)^\s*(?:sarah[,:]?\s+)?(?:(?:recherche|cherche|trouve)(?:[- ]moi)?\s+(?:sur\s+)?(?:internet|(?:le\s+)?web)|search\s+(?:the\s+)?(?:web|internet)|look\s+up\s+online)(?=\s|[:?!.,]|$)[\s:,.?!-]*"#
        guard let command = input.range(of: pattern, options: .regularExpression) else { return nil }
        return String(input[command.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
    }

    static func publicLink(_ value: String) -> URL? {
        guard let pieces = URLComponents(string: value), pieces.scheme?.lowercased() == "https",
              let host = pieces.host, !host.isEmpty, pieces.user == nil, pieces.password == nil else { return nil }
        return pieces.url
    }
}

/// Représente un message dans la conversation entre l'utilisateur et Sarah AI.
public struct Message: Identifiable, Equatable, Codable {
    public let id: UUID
    public let content: String
    public let isFromUser: Bool
    public let timestamp: Date
    public var audioDuration: TimeInterval?
    public var imageData: Data?
    public var alertEvent: AlertEvent?
    public var placeCard: SarahPlaceCardPayload?
    public var webActivity: SarahWebActivity?
    public var generatedImageURL: String?
    public var generatedMusicStyle: String?
    public var isGeneratingImage: Bool?
    public var imageGenerationPrompt: String?

    /// Agent ayant produit la réponse. Optionnel pour garder la compatibilité avec
    /// les conversations enregistrées avant l'ajout des voix multi-agents.
    public var agentID: String?

    public init(
        id: UUID = UUID(),
        content: String,
        isFromUser: Bool,
        timestamp: Date = Date(),
        audioDuration: TimeInterval? = nil,
        imageData: Data? = nil,
        alertEvent: AlertEvent? = nil,
        placeCard: SarahPlaceCardPayload? = nil,
        webActivity: SarahWebActivity? = nil,
        generatedImageURL: String? = nil,
        generatedMusicStyle: String? = nil,
        isGeneratingImage: Bool? = nil,
        imageGenerationPrompt: String? = nil,
        agentID: String? = nil
    ) {
        self.id = id
        self.content = content
        self.isFromUser = isFromUser
        self.timestamp = timestamp
        self.audioDuration = audioDuration
        self.imageData = imageData
        self.alertEvent = alertEvent
        self.placeCard = placeCard
        self.webActivity = webActivity
        self.generatedImageURL = generatedImageURL
        self.generatedMusicStyle = generatedMusicStyle
        self.isGeneratingImage = isGeneratingImage
        self.imageGenerationPrompt = imageGenerationPrompt
        self.agentID = agentID
    }

    // MARK: - Cartes d'actions structurées

    /// Détecte une vidéo YouTube réellement trouvée par YouTubeService.
    public var detectedYouTubeCard: SarahYouTubeCardPayload? {
        let prefix = "[[SARAH_YOUTUBE|"
        guard let start = content.range(of: prefix),
              let end = content.range(of: "]]", range: start.upperBound..<content.endIndex) else {
            return nil
        }

        let body = String(content[start.upperBound..<end.lowerBound])
        var values: [String: String] = [:]

        for component in body.split(separator: "|") {
            let pair = component.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            let key = String(pair[0])
            let encodedValue = String(pair[1])
            values[key] = encodedValue.removingPercentEncoding ?? encodedValue
        }

        guard let videoId = values["videoId"], !videoId.isEmpty else { return nil }

        return SarahYouTubeCardPayload(
            videoId: videoId,
            query: values["query"] ?? "",
            title: values["title"] ?? "Vidéo YouTube",
            channel: values["channel"] ?? "YouTube",
            duration: values["duration"] ?? "",
            thumbnailURL: values["thumb"] ?? "https://img.youtube.com/vi/\(videoId)/hqdefault.jpg"
        )
    }

    /// Texte visible dans la bulle. Les balises internes servant aux cartes ne
    /// sont jamais montrées à l'utilisateur.
    public var contentWithoutInlinePayloads: String {
        var visible = content
        let prefix = "[[SARAH_YOUTUBE|"

        while let start = visible.range(of: prefix),
              let end = visible.range(of: "]]", range: start.upperBound..<visible.endIndex) {
            visible.removeSubrange(start.lowerBound..<end.upperBound)
        }

        return visible.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Détecte si le message contient une image générée (URL Pollinations / Flux ou fichier local)
    public var detectedImageURL: String? {
        if let explicit = generatedImageURL, !explicit.isEmpty { return explicit }
        if content.contains("https://image.pollinations.ai/prompt/") {
            let parts = content.components(separatedBy: "https://image.pollinations.ai/prompt/")
            if parts.count > 1 {
                let urlPart = parts[1].components(separatedBy: .whitespacesAndNewlines).first ?? ""
                return "https://image.pollinations.ai/prompt/\(urlPart)"
            }
        }
        if let prompt = imageGenerationPrompt, !prompt.isEmpty {
            if let encoded = prompt.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
                return "https://image.pollinations.ai/prompt/\(encoded)?width=768&height=768&model=flux&nologo=true&enhance=true"
            }
        }
        return nil
    }

    /// Détecte si le message est une composition musicale de Sarah
    public var detectedMusicStyle: String? {
        if let explicit = generatedMusicStyle, !explicit.isEmpty { return explicit }
        if content.contains("Sarah Music Engine") || content.contains("Morceau composé") || content.contains("Moteur Musical Open Source") {
            for style in ["Lo-Fi Chill", "Synthwave Électro", "Piano Classique", "Ambiance Méditation", "Épique Cinématique", "Jazz Bossa"] {
                if content.contains(style) { return style }
            }
            return "Lo-Fi Chill"
        }
        return nil
    }

    /// Détecte si le message est un rapport d'analyse de vision
    public var isVisionReport: Bool {
        return content.contains("Éléments identifiés") || content.contains("Texte extrait (OCR)") || content.contains("Visages détectés")
    }

    /// Détecte si le message contient du code HTML (balises <html>, <!DOCTYPE html>, ou bloc de code ```html ... ```)
    public var detectedHTMLCode: String? {
        if content.contains("```html") {
            let parts = content.components(separatedBy: "```html")
            if parts.count > 1 {
                let codePart = parts[1].components(separatedBy: "```").first ?? ""
                let trimmed = codePart.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }

        if content.contains("```") {
            let parts = content.components(separatedBy: "```")
            for i in stride(from: 1, to: parts.count, by: 2) {
                var chunk = parts[i].trimmingCharacters(in: .whitespacesAndNewlines)
                if chunk.hasPrefix("html\n") || chunk.hasPrefix("xml\n") {
                    let lines = chunk.components(separatedBy: "\n")
                    chunk = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let lowerChunk = chunk.lowercased()
                if lowerChunk.contains("<!doctype html") ||
                    (lowerChunk.contains("<html") && lowerChunk.contains("</html>")) ||
                    (lowerChunk.contains("<head") && lowerChunk.contains("<body")) ||
                    (lowerChunk.contains("<div") && lowerChunk.contains("</div>") && (lowerChunk.contains("<style") || lowerChunk.contains("<script") || lowerChunk.contains("class="))) {
                    return chunk
                }
            }
        }

        let lower = content.lowercased()
        if lower.contains("<!doctype html") ||
            (lower.contains("<html") && lower.contains("</html>")) ||
            (lower.contains("<head") && lower.contains("<body") && lower.contains("</body>")) {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    public var isHTMLCode: Bool {
        return detectedHTMLCode != nil
    }

    public var formattedTime: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: timestamp)
    }

    public var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.string(from: timestamp)
    }
}

// MARK: - Extension String : Décodage Robuste des Entités HTML (iOS 12.0+ à iOS 18.0+)
extension String {

    public func decodingHTMLEntities() -> String {
        guard self.contains("&") else { return self }

        var result = self
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&rsquo;", with: "'")
            .replacingOccurrences(of: "&lsquo;", with: "'")
            .replacingOccurrences(of: "&ldquo;", with: "\"")
            .replacingOccurrences(of: "&rdquo;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&eacute;", with: "é")
            .replacingOccurrences(of: "&egrave;", with: "è")
            .replacingOccurrences(of: "&ecirc;", with: "ê")
            .replacingOccurrences(of: "&agrave;", with: "à")
            .replacingOccurrences(of: "&ccedil;", with: "ç")
            .replacingOccurrences(of: "&ocirc;", with: "ô")
            .replacingOccurrences(of: "&icirc;", with: "î")
            .replacingOccurrences(of: "&ucirc;", with: "û")
            .replacingOccurrences(of: "&iuml;", with: "ï")
            .replacingOccurrences(of: "&euml;", with: "ë")
            .replacingOccurrences(of: "&ouml;", with: "ö")
            .replacingOccurrences(of: "&uuml;", with: "ü")
            .replacingOccurrences(of: "&auml;", with: "ä")
            .replacingOccurrences(of: "&Eacute;", with: "É")
            .replacingOccurrences(of: "&Egrave;", with: "È")
            .replacingOccurrences(of: "&Agrave;", with: "À")
            .replacingOccurrences(of: "&Ccedil;", with: "Ç")

        if let regexHex = try? NSRegularExpression(pattern: "&#x([0-9a-fA-F]+);", options: []) {
            let nsStr = result as NSString
            let matches = regexHex.matches(in: result, options: [], range: NSRange(location: 0, length: nsStr.length))
            for match in matches.reversed() {
                let hexStr = nsStr.substring(with: match.range(at: 1))
                if let codePoint = UInt32(hexStr, radix: 16), let scalar = UnicodeScalar(codePoint) {
                    let charStr = String(Character(scalar))
                    if let fullRange = Range(match.range, in: result) {
                        result.replaceSubrange(fullRange, with: charStr)
                    }
                }
            }
        }

        if let regexDec = try? NSRegularExpression(pattern: "&#([0-9]+);", options: []) {
            let nsStr = result as NSString
            let matches = regexDec.matches(in: result, options: [], range: NSRange(location: 0, length: nsStr.length))
            for match in matches.reversed() {
                let decStr = nsStr.substring(with: match.range(at: 1))
                if let codePoint = UInt32(decStr, radix: 10), let scalar = UnicodeScalar(codePoint) {
                    let charStr = String(Character(scalar))
                    if let fullRange = Range(match.range, in: result) {
                        result.replaceSubrange(fullRange, with: charStr)
                    }
                }
            }
        }

        return result
    }
}
