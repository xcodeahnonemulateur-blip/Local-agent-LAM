import Foundation
import SwiftUI
import Combine
import AVFoundation
import UIKit

/// Mode d'affichage actif de l'application Sarah AI
public enum AppMode: String, Codable {
    case text
}

/// État de la boucle vocale en direct
public enum VoiceInteractionStatus: Equatable {
    case idle
    case starting
    case listening(level: Float)
    case processing
    case speaking
    case error(String)
}

// MARK: - Office day schedule
enum BureauOfficeDaySchedule {
    enum Staff: Int, CaseIterable, Equatable { case yohan, ethel, raphael }
    enum Reason: Int, CaseIterable, Equatable { case sick, familyIllness, football }
    struct Event: Equatable {
        let staff: Staff
        let reason: Reason
        var remotelyAvailable: Bool { reason != .sick }

        var explanation: String {
            switch reason {
            case .sick: return "Est malade et indisponible aujourd’hui."
            case .familyIllness: return "A dû s’occuper d’un proche malade. Joignable en audio."
            case .football: return "Est parti plus tôt pour le foot. Joignable en audio."
            }
        }
    }

    /// Une interruption au maximum par semaine locale, et seulement une semaine sur deux.
    /// Pas de nouveau tirage à chaque message ni au changement de vue.
    static func event(at date: Date, calendar: Calendar = .current) -> Event? {
        let week = calendar.component(.weekOfYear, from: date)
        let year = calendar.component(.yearForWeekOfYear, from: date)
        guard week.isMultiple(of: 2) else { return nil }

        let slot = year + week / 2
        // Du mardi au vendredi, pour éviter de perturber chaque ouverture du bureau.
        guard calendar.component(.weekday, from: date) == 3 + slot % 4 else { return nil }
        let staff = Staff.allCases[slot % Staff.allCases.count]
        let reason = Reason.allCases[(slot / Staff.allCases.count) % Reason.allCases.count]
        guard reason != .football || calendar.component(.hour, from: date) >= 16 else { return nil }
        return Event(staff: staff, reason: reason)
    }
}
// MARK: - End Office day schedule

// MARK: - BureauAgentCall parser (Foundation only; executed by the regression test)
enum BureauAgentCallCommand {
    static func normalize(_ input: String) -> String {
        input.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr"))
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    static func startsYohanCall(_ input: String) -> Bool {
        let text = normalize(input)
        let full = text.hasPrefix("sarah ") ? String(text.dropFirst(6)) : text
        let prefixes = ["donne moi", "passe moi", "appelle", "fais venir", "agent appel"]
        for prefix in prefixes {
            for name in ["yohan", "yoann", "yoan", "johan"] {
                let request = prefix + " " + name
                if full == request { return true }
                guard full.hasPrefix(request + " ") else { continue }
                let rest = String(full.dropFirst(request.count + 1))
                if ["je veux qu il me traduise un mot", "j aimerais qu il me traduise un mot",
                    "je voudrais qu il me traduise un mot", "pour traduire un mot",
                    "pour qu il me traduise un mot", "il faut qu il me traduise un mot",
                    "s il te plait"].contains(rest) { return true }
            }
        }
        return false
    }

    struct PointTranslation: Equatable {
        enum Target: String, Equatable { case hebrew = "he", french = "fr", english = "en" }
        let target: Target?
        let word: String?
        var source: Target? = nil
    }

    /// Une commande courte et autonome, jamais un fragment trouvé dans une autre demande.
    static func pointTranslation(_ input: String) -> PointTranslation? {
        let compact = normalize(input)
        let short = compact.hasPrefix("sarah ") ? String(compact.dropFirst(6)) : compact
        let direct = ["traduis", "traduit", "traduire", "traduis moi", "traduis vas y", "vas y traduis",
                      "traduis s il te plait", "peux tu traduire", "tu peux traduire",
                      "je veux traduire", "je voudrais traduire", "j aimerais traduire"]
        let meaning = ["ca veut dire quoi", "ca veut dire quoi ce mot", "que veut dire ce mot",
                       "qu est ce que ca veut dire", "qu est ce que ce mot veut dire"]
        if direct.contains(short) || meaning.contains(short) {
            return PointTranslation(target: nil, word: nil)
        }
        let options: [(String, PointTranslation.Target)] = [
            ("hebreu", .hebrew), ("francais", .french), ("anglais", .english)
        ]
        for (locale, target) in options {
            if direct.contains(where: {
                short == $0 + " en " + locale || short == $0 + " en " + locale + " s il te plait"
            }) {
                return PointTranslation(target: target, word: nil)
            }
        }

        // « Comment on dit … » is a point question, not a request to open the live microphone.
        let howToSay = #"(?i)^\s*(?:sarah[\s,:]+)?(?:(?:(?:je veux|je voudrais|j['’]aimerais)\s+que\s+tu\s+me\s+di(?:s|ses)|dis[- ]moi|(?:tu peux|peux[- ]tu)\s+me\s+dire)[\s,:]+)?comment\s+(?:on\s+dit|dit[- ]on|dire)\s+(?:le\s+mot\s+)?"#
        let language = #"(h[ée]breu|fran[çc]ais|anglais)"#
        let ending = #"\s*[.?!]*\s*$"#
        if let values = captures(howToSay + #"(.+?)\s+en\s+"# + language + #"[\s,]+\s*(?:vers|en)\s+"# + language + ending, in: input),
           let word = pointWord(values[0]),
           let source = options.first(where: { $0.0 == normalize(values[1]) })?.1,
           let target = options.first(where: { $0.0 == normalize(values[2]) })?.1 {
            return PointTranslation(target: target, word: word, source: source)
        }
        if let values = captures(howToSay + #"(.+?)\s+en\s+"# + language + ending, in: input),
           let word = pointWord(values[0]), let target = options.first(where: { $0.0 == normalize(values[1]) })?.1 {
            return PointTranslation(target: target, word: word)
        }

        // Les captures proviennent du texte d'origine : conserver accents, apostrophes et hébreu.
        let translation = #"(?i)^\s*(?:sarah[\s,:]+)?(?:(?:je veux|je voudrais|j['’]aimerais|tu peux|peux[- ]tu)\s+)?(?:traduis(?:[- ]moi)?|traduit|traduire)\s+(?:le\s+mot\s+)?(.+?)\s+en\s+(h[ée]breu|fran[çc]ais|anglais)\s*[.?!]*\s*$"#
        if let values = captures(translation, in: input),
           let word = pointWord(values[0]), let target = options.first(where: { $0.0 == normalize(values[1]) })?.1 {
            return PointTranslation(target: target, word: word)
        }
        let targetFirst = #"(?i)^\s*(?:sarah[\s,:]+)?(?:traduis(?:[- ]moi)?|traduit|traduire)\s+en\s+(h[ée]breu|fran[çc]ais|anglais)[\s,:]+(?:le\s+mot\s+)?(.+?)\s*[.?!]*\s*$"#
        if let values = captures(targetFirst, in: input),
           let target = options.first(where: { $0.0 == normalize(values[0]) })?.1, let word = pointWord(values[1]) {
            return PointTranslation(target: target, word: word)
        }
        let definition = #"(?i)^\s*(?:sarah[\s,:]+)?(?:[çc]a veut dire quoi|que veut dire)\s+(?:le\s+mot\s+)?(.+?)\s*[.?!]*\s*$"#
        if let values = captures(definition, in: input), let word = pointWord(values[0]) {
            return PointTranslation(target: nil, word: word)
        }
        return nil
    }

    /// Accepte un mot, ou quelques mots explicitement entourés de guillemets.
    static func pointWord(_ input: String) -> String? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let quotes: [(Character, Character)] = [("«", "»"), ("“", "”"), ("\"", "\"")]
        let bounded = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
        if quotes.contains(where: { bounded.first == $0.0 && bounded.last == $0.1 }) {
            let tokens = bare.split(whereSeparator: \.isWhitespace)
            guard (1...6).contains(tokens.count), tokens.allSatisfy({ isSimpleWord(String($0)) }) else { return nil }
            return bare
        }
        return isSimpleWord(bare) ? bare : nil
    }

    private static func captures(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let values = (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        return values.count == match.numberOfRanges - 1 ? values : nil
    }

    static func relayedWord(_ input: String) -> String? {
        let pattern = #"(?i)^\s*(?:dis[- ]moi\s+)?sarah\s*[,，]?\s*(?:tu peux|peux[- ]tu)\s+dire\s+[àa]\s+(?:yohan|yoann|yoan|johan)\s*[,：:]?\s*(?:[çc]a veut dire quoi|que veut dire)\s+(.+?)\s*[?!.]*\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
              let wordRange = Range(match.range(at: 1), in: input) else { return nil }
        let word = String(input[wordRange]).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return isSimpleWord(word) ? word : nil
    }

    static func cancelsCall(_ input: String) -> Bool {
        ["raccroche", "annule", "annule l appel", "raccrocher", "laisse tomber"].contains(normalize(input))
    }

    static func hebrewTransliteration(_ input: String) -> String? {
        switch normalize(input) {
        case "shalom", "chalom": return "שלום"
        default: return nil
        }
    }

    static func isSimpleWord(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let tokens = trimmed.split(whereSeparator: \.isWhitespace)
        return tokens.count == 1 && trimmed.contains(where: \.isLetter)
            && trimmed.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" || $0 == "-" }
    }
}
// MARK: - End BureauAgentCall parser

/// Traduction d'Agent Appel et d'Agent Chat ; moteurs installés seulement.
@MainActor
enum BureauAgentChatLocal {
    struct Translation {
        let display: String
        let spoken: String
        let attribution: String
    }

    static func translate(
        _ payload: String, preferredTarget: TranslationEngine.TargetLanguage? = nil, preferredSource: String? = nil
    ) async -> Translation {
        let engine = TranslationEngine.shared
        let intent = engine.parseTranslationIntent(input: payload)
        let bare = payload.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let sample = intent?.textToTranslate ?? bare
        let canonicalHebrew = BureauAgentCallCommand.hebrewTransliteration(sample)
        let sourceText = canonicalHebrew ?? sample
        let requestedTarget = intent?.targetLanguage ?? preferredTarget
        let source = canonicalHebrew != nil && requestedTarget != .hebrew
            ? "he" : (preferredSource ?? intent?.sourceLanguage ?? engine.detectLanguage(text: sample))
        let target: TranslationEngine.TargetLanguage = requestedTarget ?? (source == "he" ? .french : .hebrew)
        let result = await engine.translateDetailed(
            text: source == "he" ? sourceText : sample, sourceLang: source, targetLang: target,
            quality: .best, allowModelDownload: false
        )
        let valid = result.flatMap { $0.engine == .none ? nil : $0 }
        let spoken = valid?.text ?? "Traduction indisponible avec les langues installées."
        return Translation(display: valid.map { "« \(bare) » : \($0.text)" } ?? spoken,
                           spoken: spoken, attribution: valid?.engine.attribution.map { "\n\n" + $0 } ?? "")
    }

    static func reply(to text: String, as agent: AgentType, history: String) async -> String {
        guard QwenLocalCodeRuntime.shared.isRuntimeLinked else {
            return "Cette version ne contient pas le moteur de conversation. Une mise à jour de LAM est nécessaire."
        }
        guard let modelURL = BackgroundModelDownloader.readyConversationModelURL else {
            BackgroundModelDownloader.requestConversationModelInstaller()
            return "Installe le modèle de conversation dans Sarah Engine, puis réessaie ce message."
        }
        let system = "Tu es \(agent.displayName), un agent local dans le bureau de Sarah. Réponds avec concision en français, sans lancer aucune action, sans accès réseau, ni prétendre avoir utilisé le micro ou la caméra."
        let prompt = history.isEmpty ? text : "Historique de ce fil :\n" + history + "\n\nDernier message :\n" + text
        return await withCheckedContinuation { continuation in
            QwenLocalCodeRuntime.shared.generate(
                modelURL: modelURL, system: system, user: prompt, maxTokens: 192
            ) { result in
                let response = (try? result.get())?.trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: response.flatMap { $0.isEmpty ? nil : $0 }
                                    ?? "Le moteur local n’a pas généré de réponse.")
            }
        }
    }
}

/// ViewModel principal orchestrant l'écosystème à 4 agents (Sarah, Tom, Raphaël, Yohan),
/// le Voice Orb, le studio VAI Coding, la reconnaissance vocale Apple Speech et la synthèse vocale multi-voix.
@available(iOS 14.0, *)
@MainActor
public final class ChatViewModel: ObservableObject {
    
    // MARK: - Published UI State
    @Published public var activeAgent: AgentType = .sarah
    @Published public var appMode: AppMode = .text
    @Published public var conversations: [Conversation] = []
    @Published public var currentConversationId: UUID? = nil {
        didSet {
            if oldValue != currentConversationId {
                pendingWebActivity = nil
                liveWebActivityID = nil
                bureauWebsiteRequest = nil
                websiteBuildRequest = nil
                isShowingWebsiteBuilder = false
                bureauAgentCall = nil
                let leftPinnedFile = oldValue.flatMap { old in
                    conversations.first(where: { $0.id == old })?.codeHandoff
                } != nil
                if leftPinnedFile || isCodingHandoffActive {
                    textRequestID = nil
                    isTyping = false
                    voiceStatus = .idle
                    activeAgent = isCodingHandoffActive ? .esther : .sarah
                }
            }
        }
    }
    @Published public var messages: [Message] = []
    @Published private(set) var pendingWebActivity: SarahWebActivity?
    @Published private(set) var liveWebActivityID: UUID?
    @Published public var inputText: String = ""
    @Published public var isTyping: Bool = false
    @Published public var voiceStatus: VoiceInteractionStatus = .idle
    @Published public var liveTranscriptionText: String = ""
    @Published public var micInputLevel: Float = 0.0
    @Published public var learnedMemories: [String: String] = [:]
    @Published public var isSpeaking: Bool = false
    @Published public var currentSpeakingText: String? = nil
    @Published public var isMicRunning: Bool = false
    @Published public var isContinuousConversationActive: Bool = false
    @Published public var isVoiceMicrophoneMuted: Bool = false
    @Published private(set) var isAvatarCallActive = false
    @Published var isAvatarCallExpanded = false
    @Published var avatarPiPError = false
    lazy var avatarPiP = LAMAvatarPictureInPicture()
    
    // MARK: - Navigation, Studio VAI Coding & Voice Orb
    @Published var isShowingBureau = false
    let bureauAgentChatStore = BureauAgentChatStore()
    @Published public var isDrawerOpen: Bool = false
    @Published public var drawerProgress: CGFloat = 0.0
    @Published public var searchQuery: String = ""
    @Published public var isSearchActive: Bool = false
    @Published public var isShowingVoiceOrbModal: Bool = false {
        didSet {
            if !isShowingVoiceOrbModal { didRequestVoiceStart = false }
        }
    }
    private var didRequestVoiceStart = false
    @Published public var isShowingVAICodingStudio: Bool = false
    @Published var isShowingMotionDesign = false
    struct AssistanceRequest: Identifiable {
        let id = UUID()
        let kind: AssistedActionKind
        var date: Date? = nil
        var text: String = ""
    }
    @Published var assistanceRequest: AssistanceRequest?
    private var pendingAssistanceID: UUID?
    struct BureauWebsiteRequest {
        let startedAt = Date()
        let messageID: UUID
        let text: String
    }
    @Published var bureauWebsiteRequest: BureauWebsiteRequest?
    struct WebsiteBuildRequest {
        let instruction: String
        let isRefinement: Bool
    }
    @Published private(set) var websiteBuildRequest: WebsiteBuildRequest?

    struct BureauAgentCall {
        enum Stage: Equatable {
            case awaitingWord
            case translating(String)
            case answered(replyID: UUID, text: String)
        }
        let id: UUID
        let conversationID: UUID
        let voiceSession: UUID?
        let visitsSarah: Bool
        let remote: Bool
        let preferredTarget: BureauAgentCallCommand.PointTranslation.Target?
        var stage: Stage
        var deskInput: String? = nil
        var deskOutput: String? = nil
        var deskDisplay: String { deskOutput ?? "Traduction en cours…" }
    }
    @Published private(set) var bureauAgentCall: BureauAgentCall?
    @Published private var dismissedYohanDeskID: UUID?

    var activeYohanDeskCall: BureauAgentCall? {
        guard isShowingBureau, !isShowingWebsiteBuilder, bureauWebsiteRequest == nil,
              let call = bureauAgentCall, !call.remote, call.id != dismissedYohanDeskID,
              call.deskInput != nil else { return nil }
        return call
    }

    func closeYohanDesk() {
        dismissedYohanDeskID = bureauAgentCall?.id
    }

    func officeEvent(for agent: AgentType, at date: Date = Date()) -> BureauOfficeDaySchedule.Event? {
        guard let event = BureauOfficeDaySchedule.event(at: date) else { return nil }
        switch (event.staff, agent) {
        case (.yohan, .yohan), (.ethel, .ethel), (.raphael, .esther): return event
        default: return nil
        }
    }

    var officeVisitActive = false
    @Published private(set) var officeMeetingEnd: Date?

    func enterOfficeVisit() {
        guard !officeVisitActive else { return }
        officeVisitActive = true
        let now = Date()
        let defaults = UserDefaults.standard
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let previous = defaults.object(forKey: "officeMeetingStart") as? Date
        if let previous, previous.addingTimeInterval(300) > now {
            scheduleMeetingEnd(previous.addingTimeInterval(300))
            return
        }
        officeMeetingEnd = nil
        if let previous, let next = calendar.date(byAdding: .day, value: 3, to: calendar.startOfDay(for: previous)), today < next { return }
        if defaults.object(forKey: "officeVisitDay") as? Date != today {
            defaults.set(today, forKey: "officeVisitDay")
            defaults.set(Int.random(in: 2...4), forKey: "officeMeetingVisit")
            defaults.set(0, forKey: "officeVisitCount")
        }
        let count = defaults.integer(forKey: "officeVisitCount") + 1
        defaults.set(count, forKey: "officeVisitCount")
        guard count >= defaults.integer(forKey: "officeMeetingVisit"), !isTyping,
              bureauWebsiteRequest == nil, bureauAgentCall == nil, !isShowingWebsiteBuilder,
              !isContinuousConversationActive, !LiveTranslationSession.shared.isActive else { return }
        defaults.set(now, forKey: "officeMeetingStart")
        scheduleMeetingEnd(now.addingTimeInterval(300))
    }

    private func scheduleMeetingEnd(_ end: Date) {
        officeMeetingEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, end.timeIntervalSinceNow)) { [weak self] in
            if self?.officeMeetingEnd == end { self?.officeMeetingEnd = nil }
        }
    }

    func finishWebsiteHandoff(_ id: UUID) {
        guard bureauWebsiteRequest?.messageID == id else { return }
        isShowingWebsiteBuilder = true
        bureauWebsiteRequest = nil
    }
    func cancelWebsiteBrief() {
        isShowingWebsiteBuilder = false
        websiteBuildRequest = nil
    }
    @Published public var isShowingWebsiteBuilder: Bool = false
    @Published public var websiteVoiceCommand: String = ""
    @Published public var websiteVoiceCommandSequence: Int = 0
    @Published public var vaiCurrentCode: String? = nil
    @Published public var websiteDraft: WebsiteBrief? = nil
    
    public var isGeneratingResponse: Bool {
        get { isTyping }
        set { isTyping = newValue }
    }
    
    // MARK: - Services
    // Les services lourds sont résolus à la demande. Sur certaines bêtas iOS,
    // initialiser Speech/AVAudioEngine/AVSpeechSynthesizer avant le premier frame
    // peut faire tomber le processus. Le chat peut donc toujours démarrer seul.
    private var aiService: AIService { AIService.shared }
    private var notificationService: NotificationService { NotificationService.shared }
    private var storageService: StorageService { StorageService.shared }
    private var multiAgentCoordinator: MultiAgentCoordinator { MultiAgentCoordinator.shared }
    private var voiceManager: MultiAgentVoiceManager { MultiAgentVoiceManager.shared }
    private var haptics: HapticService { HapticService.shared }

    private var cancellables = Set<AnyCancellable>()
    private var isVoicePipelinePrepared = false
    private var shouldResumeVoiceAfterSystemInterruption = false
    private var websiteGenerationID = UUID()
    private var isBargeInMonitorActive = false
    // Identifie la session vocale pour que les reprises différées ne rallument
    // jamais le micro après une fermeture ou une mise en sourdine.
    private var voiceSessionGeneration = UUID()

    public init() {
        restorePersistedState()
        setupModeObserver()
        bindCoreServices()
    }


    public func appendVisionAnalysis(image: UIImage, result: LocalVisionEngine.VisionAnalysisResult) {
        let imageData = image.jpegData(compressionQuality: 0.88)
        let textSuffix = result.detectedText.isEmpty ? "" : "\n\n📝 **Texte détecté** : \(result.detectedText)"
        appendMessage(
            Message(
                content: "👁️ **Vision locale**\n\n\(result.naturalSpokenResponse)\(textSuffix)",
                isFromUser: false,
                imageData: imageData
            )
        )
    }

    public func appendImportedFile(url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent.isEmpty ? "Fichier" : url.lastPathComponent
        do {
            let data = try Data(contentsOf: url)
            let previewData = data.prefix(24_000)
            let preview = String(data: previewData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var content = "📎 **Fichier ajouté : \(name)**"
            if let preview, !preview.isEmpty {
                content += "\n\n```\n\(String(preview.prefix(8_000)))\n```"
            }
            appendMessage(Message(content: content, isFromUser: true))
            if inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                inputText = "Analyse le fichier \(name)"
            }
        } catch {
            inputText = "Impossible d'ouvrir \(name) : \(error.localizedDescription)"
        }
    }
    
    // MARK: - Liaison des Services

    private func bindCoreServices() {
        NotificationCenter.default.publisher(for: .sarahStartNewChat)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.startNewChat()
            }
            .store(in: &cancellables)
            
        NotificationCenter.default.publisher(for: .sarahClearCurrentChat)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.startNewChat()
            }
            .store(in: &cancellables)
            
        NotificationCenter.default.publisher(for: .sarahAgentSelected)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notif in
                if let agent = notif.object as? AgentType {
                    self?.activeAgent = agent
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSNotification.Name("SarahGeneratedImageReady"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self,
                      let image = notification.userInfo?["image"] as? UIImage,
                      let data = image.jpegData(compressionQuality: 0.94) else { return }
                let prompt = notification.userInfo?["prompt"] as? String ?? "Image générée"
                let model = notification.userInfo?["modelName"] as? String ?? "modèle image local"
                self.activeAgent = .ethel
                self.appendMessage(Message(
                    content: "🎨 **Image générée**\n\n\(prompt)\n\nModèle : \(model)",
                    isFromUser: false,
                    imageData: data
                ))
            }
            .store(in: &cancellables)
    }

    private func ensureVoicePipelinePrepared() {
        guard !isVoicePipelinePrepared else { return }
        isVoicePipelinePrepared = true

        setupVoicePipeline()

        ObservableSpeechRecognizer.shared.$isListening
            .receive(on: DispatchQueue.main)
            .sink { [weak self] listening in
                guard let self = self else { return }
                // Ignorer les notifications Combine retardées si l'utilisateur
                // a entre-temps coupé la session ou désactivé le micro.
                guard self.isContinuousConversationActive,
                      !self.isVoiceMicrophoneMuted else {
                    self.isMicRunning = false
                    return
                }
                self.isMicRunning = listening
                if listening {
                    self.voiceStatus = .listening(level: self.micInputLevel)
                }
            }
            .store(in: &cancellables)
            
        ObservableSpeechRecognizer.shared.$micEnergyLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                self?.micInputLevel = level
            }
            .store(in: &cancellables)


        NotificationCenter.default.publisher(for: NSNotification.Name("WhisperSpeechRecognizerStateChanged"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self = self else { return }
                switch WhisperSpeechRecognizer.shared.state {
                case .idle:
                    if self.isTyping {
                        self.voiceStatus = .processing
                    } else if self.isContinuousConversationActive,
                       !self.isVoiceMicrophoneMuted,
                       !self.voiceManager.isSpeaking,
                       !WhisperSpeechRecognizer.shared.isListening {
                        self.voiceStatus = .idle
                    }
                case .listening:
                    self.isMicRunning = true
                    self.voiceStatus = .listening(level: self.micInputLevel)
                case .processing:
                    self.voiceStatus = .processing
                case .error(let message):
                    self.isMicRunning = false
                    self.voiceStatus = .error(message)
                }
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Persistance des Données & Restauration
    
    public func restorePersistedState() {
        let savedState = storageService.loadState()
        self.learnedMemories = savedState.learnedMemories
        self.conversations = savedState.conversations
        
        if let currentId = savedState.currentConversationId,
           let existing = self.conversations.first(where: { $0.id == currentId }) {
            self.currentConversationId = existing.id
            self.messages = existing.messages
        } else if let first = self.conversations.first {
            self.currentConversationId = first.id
            self.messages = first.messages
        } else {
            self.conversations = []
            self.currentConversationId = nil
            self.messages = []
        }

        // Après une relance complète, ouvrir un chat vierge sans appeler startNewChat().
        // startNewChat() initialise la voix, la mémoire sémantique et d'autres moteurs lourds ;
        // aucun de ces composants ne doit être touché pendant le démarrage du processus.
        if SessionTimeoutManager.shared.consumeColdLaunchFreshChatRequest() {
            currentConversationId = nil
            messages = []
            inputText = ""
            appMode = .text
            isDrawerOpen = false
            drawerProgress = 0
            activeAgent = .sarah
            return
        }
        // Le moteur IA est synchronisé au premier envoi, pas au lancement.
    }
    
    public func persistCurrentState() {
        if let currentId = currentConversationId,
           let index = conversations.firstIndex(where: { $0.id == currentId }) {
            conversations[index].messages = messages
            conversations[index].updatedAt = Date()
        }
        
        var state = storageService.loadState()
        state.conversations = self.conversations
        state.currentConversationId = self.currentConversationId
        state.learnedMemories = self.learnedMemories
        storageService.saveState(state)
    }
    
    // MARK: - Discussions & Tiroir Latéral
    
    public var filteredPinnedConversations: [Conversation] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return conversations.filter { $0.isPinned && !$0.isArchived }
            .filter { query.isEmpty || $0.title.lowercased().contains(query) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    
    public var filteredRecentConversations: [Conversation] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return conversations.filter { !$0.isPinned && !$0.isArchived }
            .filter { query.isEmpty || $0.title.lowercased().contains(query) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    
    public func startNewChat(silently: Bool = false) {
        if !silently {
            haptics.buttonTap()
            isShowingBureau = false
        }
        voiceManager.stop()
        AIProgressiveScheduler.shared.cancelAllTasks()
        let newSessionId = UUID()
        currentConversationId = newSessionId
        messages = []
        inputText = ""
        appMode = .text
        isDrawerOpen = false
        drawerProgress = 0.0
        activeAgent = .sarah
        aiService.syncHistoryFromMessages([])
        SemanticMemoryIndex.shared.clearSessionContext()
        ConversationContext.shared.reset()
        SarahBrainEngine.shared.clearSessionHistory()
        SessionTimeoutManager.shared.recordAppBackgroundTime()
        persistCurrentState()
    }
    
    public func selectConversation(_ conv: Conversation) {
        haptics.buttonTap()
        voiceManager.stop()
        AIProgressiveScheduler.shared.cancelAllTasks()
        currentConversationId = conv.id
        isShowingBureau = false
        messages = conv.messages
        appMode = .text
        isDrawerOpen = false
        drawerProgress = 0.0
        aiService.syncHistoryFromMessages(conv.messages)
        SemanticMemoryIndex.shared.clearSessionContext()
        ConversationContext.shared.reset()
        SarahBrainEngine.shared.clearSessionHistory()
        persistCurrentState()
    }
    
    public func togglePinConversation(_ conv: Conversation) {
        haptics.buttonTap()
        if let index = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[index].isPinned.toggle()
            persistCurrentState()
        }
    }
    
    public func renameConversation(_ conv: Conversation, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        haptics.buttonTap()
        if let index = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[index].title = trimmed
            persistCurrentState()
        }
    }
    
    public func deleteConversation(_ conv: Conversation) {
        haptics.memoryDeleted()
        AIProgressiveScheduler.shared.cancelAllTasks()
        conversations.removeAll(where: { $0.id == conv.id })
        
        let convUUID = conv.id.uuidString
        DispatchQueue.global(qos: .background).async {
            SQLiteChatDatabase.shared.deleteConversationByUUID(uuid: convUUID)
        }
        
        if currentConversationId == conv.id {
            if let next = conversations.first {
                selectConversation(next)
            } else {
                startNewChat()
            }
        }
        persistCurrentState()
    }
    
    public func deleteAllConversations() {
        haptics.memoryDeleted()
        voiceManager.stop()
        AIProgressiveScheduler.shared.cancelAllTasks()
        conversations.removeAll()
        messages.removeAll()
        currentConversationId = nil
        inputText = ""
        aiService.syncHistoryFromMessages([])
        SemanticMemoryIndex.shared.clearSessionContext()
        ConversationContext.shared.reset()
        SarahBrainEngine.shared.clearSessionHistory()
        SQLiteChatDatabase.shared.clearAllHistory()
        persistCurrentState()
    }
    
    public func archiveConversation(_ conv: Conversation) {
        haptics.buttonTap()
        if let index = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[index].isArchived = true
            if currentConversationId == conv.id {
                startNewChat()
            }
            persistCurrentState()
        }
    }

    public func unarchiveConversation(_ conv: Conversation) {
        haptics.buttonTap()
        if let index = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[index].isArchived = false
            persistCurrentState()
        }
    }

    public var filteredArchivedConversations: [Conversation] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return conversations.filter { $0.isArchived }
            .filter { query.isEmpty || $0.title.lowercased().contains(query) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    
    public func openDrawer() {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            isDrawerOpen = true
            drawerProgress = 1.0
        }
    }
    
    public func closeDrawer() {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            isDrawerOpen = false
            drawerProgress = 0.0
        }
    }
    
    public func switchToChat() {
        haptics.buttonTap()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
            appMode = .text
            isDrawerOpen = false
            drawerProgress = 0.0
        }
    }
    
    private func setupModeObserver() {
        $appMode
            .sink { [weak self] _ in
                guard let self = self else { return }
                self.persistCurrentState()
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Pipeline Vocale Whisper & Multi-Agents
    
    private func setupVoicePipeline() {
        WhisperSpeechRecognizer.shared.onPartialTranscription = { [weak self] partial in
            self?.liveTranscriptionText = partial
        }
        
        WhisperSpeechRecognizer.shared.onVoiceActivity = { [weak self] in
            guard let self = self,
                  self.isContinuousConversationActive,
                  !self.isVoiceMicrophoneMuted,
                  self.isBargeInMonitorActive,
                  self.voiceManager.isSpeaking else { return }

            // AVAudioSession .voiceChat fournit l'annulation d'écho. Dès qu'une
            // vraie voix traverse le VAD Whisper, Sarah s'arrête immédiatement,
            // mais Whisper continue d'enregistrer la nouvelle phrase utilisateur.
            self.currentSpeakingText = self.voiceManager.currentSpokenText
            self.isBargeInMonitorActive = false
            self.voiceManager.stop()
            self.isSpeaking = false
            self.voiceStatus = .listening(level: self.micInputLevel)
        }

        WhisperSpeechRecognizer.shared.onFinalTranscription = { [weak self] finalTranscription in
            // Ignorer un résultat retardé après l’arrêt ou la mise en sourdine du micro.
            guard let self = self, self.isContinuousConversationActive,
                  !self.isVoiceMicrophoneMuted else { return }
            let cleaned = finalTranscription.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                // Whisper peut rendre une transcription vide sur une pause ou
                // un bruit. Sans reprise explicite, le mode vocal restait figé
                // jusqu'à un second appui sur l'orbe.
                self.voiceStatus = .starting
                self.scheduleVoiceListeningRecovery()
                return
            }
            self.liveTranscriptionText = ""
            if self.voiceManager.isSpeaking {
                self.isBargeInMonitorActive = false
                self.voiceManager.stop()
                self.isSpeaking = false
            }
            self.sendMessage(cleaned, isSpokenInput: true)
        }
        
        voiceManager.onSpeechStarted = { [weak self] in
            guard let self = self else { return }
            self.isSpeaking = true
            self.currentSpeakingText = self.voiceManager.currentSpokenText
            self.voiceStatus = .speaking
            self.haptics.speechStarted()

            guard self.isContinuousConversationActive,
                  !self.isVoiceMicrophoneMuted else {
                self.isBargeInMonitorActive = false
                self.isMicRunning = false
                return
            }

            self.isBargeInMonitorActive = true
            AudioSessionManager.shared.restoreContinuousVoiceSessionIfNeeded()
            if !WhisperSpeechRecognizer.shared.isListening {
                WhisperSpeechRecognizer.shared.startListening(
                    autoFinalizeOnSilence: true,
                    preserveActiveSpeech: true
                )
            }
            self.isMicRunning = WhisperSpeechRecognizer.shared.isListening
        }
        
        voiceManager.onSpeechFinished = { [weak self] in
            guard let self = self else { return }
            self.isSpeaking = false
            self.currentSpeakingText = nil
            self.haptics.speechFinished()

            let finishedWithoutBargeIn = self.isBargeInMonitorActive
            self.isBargeInMonitorActive = false

            guard self.isContinuousConversationActive,
                  !self.isVoiceMicrophoneMuted else {
                self.voiceStatus = .idle
                return
            }

            if finishedWithoutBargeIn {
                // Sarah a fini normalement. On jette le tampon utilisé uniquement
                // pour surveiller une interruption afin qu'aucun résidu d'écho ne
                // devienne un faux message, puis on repart sur une capture propre.
                WhisperSpeechRecognizer.shared.stopListening()
                self.isMicRunning = false
                self.voiceStatus = .starting
                let session = self.voiceSessionGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                    guard self.voiceSessionGeneration == session,
                          self.isContinuousConversationActive,
                          !self.isVoiceMicrophoneMuted,
                          !self.voiceManager.isSpeaking else { return }
                    WhisperSpeechRecognizer.shared.startListening(
                        autoFinalizeOnSilence: true,
                        preserveActiveSpeech: true
                    )
                    self.isMicRunning = WhisperSpeechRecognizer.shared.isListening
                    self.voiceStatus = self.isMicRunning ? .listening(level: self.micInputLevel) : .starting
                    if !self.isMicRunning { self.scheduleVoiceListeningRecovery() }
                }
            } else {
                // Barge-in : Whisper est déjà en train d'enregistrer l'utilisateur.
                self.isMicRunning = WhisperSpeechRecognizer.shared.isListening
                self.voiceStatus = self.isMicRunning ? .listening(level: self.micInputLevel) : .starting
            }
        }
    }
    
    // Vérifie une seule fois que la capture reprend après une transcription vide.
    // Les callbacks tardifs sont ignorés dès qu'une session est fermée.
    private func scheduleVoiceListeningRecovery(after delay: TimeInterval = 0.35) {
        let session = voiceSessionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self,
                  self.voiceSessionGeneration == session,
                  self.isContinuousConversationActive,
                  !self.isVoiceMicrophoneMuted,
                  !self.isTyping,
                  !self.voiceManager.isSpeaking else { return }

            let recognizer = WhisperSpeechRecognizer.shared
            if recognizer.isListening { return }
            // L'initialisation du modèle et une inférence déjà en cours ont
            // priorité. La reprise se fera à la fin, sans second appui.
            if WhisperService.shared.isTranscribing || WhisperService.shared.isModelLoading {
                self.scheduleVoiceListeningRecovery(after: 0.8)
                return
            }
            if WhisperService.shared.lastError != nil { return }

            AudioSessionManager.shared.restoreContinuousVoiceSessionIfNeeded()
            recognizer.startListening(autoFinalizeOnSilence: true, preserveActiveSpeech: true)
            self.isMicRunning = recognizer.isListening
            self.voiceStatus = self.isMicRunning ? .listening(level: self.micInputLevel) : .starting
        }
    }

    // The phone button starts one continuous session with the selected agent.
    // Presentations (chat, full screen and AVKit PiP) never start it again.
    func beginAvatarCall() {
        guard UIApplication.shared.applicationState == .active,
              !LiveTranslationSession.shared.isActive else { return }
        guard !isAvatarCallActive else { return }
        isShowingVoiceOrbModal = false
        isAvatarCallExpanded = false
        avatarPiPError = false
        isAvatarCallActive = true
        if !isContinuousConversationActive { startVoiceConversation() }
    }

    /// The system may start PiP just after entering the background.
    /// Give that transition a bounded grace period, then release the mic
    /// if AVKit did not actually open a window. Old callbacks cannot end a new call.
    func handleAvatarCallBackground() {
        guard isAvatarCallActive, isContinuousConversationActive else { return }
        if avatarPiP.isActive { return }
        guard avatarPiP.hasConfiguredSource else {
            stopVoiceConversation()
            return
        }
        let generation = voiceSessionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.voiceSessionGeneration == generation,
                  self.isAvatarCallActive,
                  UIApplication.shared.applicationState == .background,
                  !self.avatarPiP.isActive else { return }
            self.stopVoiceConversation()
        }
    }

    // Called only by the explicit voice buttons, never by navigation.
    func requestVoiceModeFromButton() {
        guard !LiveTranslationSession.shared.isActive else { return }
        if isAvatarCallActive {
            isAvatarCallExpanded = true
            return
        }
        if !isContinuousConversationActive {
            didRequestVoiceStart = true
        }
        activeAgent = .sarah
        isShowingVoiceOrbModal = true
    }

    // Presenting or recreating a SwiftUI sheet cannot arm the microphone by itself.
    func consumeRequestedVoiceStart() {
        guard didRequestVoiceStart else { return }
        didRequestVoiceStart = false
        guard isShowingVoiceOrbModal,
              UIApplication.shared.applicationState == .active,
              !isContinuousConversationActive,
              !LiveTranslationSession.shared.isActive else { return }
        startVoiceConversation()
    }

    /// Speaks one contextual instruction from the website builder.
    public func speakWebsiteGuide(_ text: String) {
        ensureVoicePipelinePrepared()
        guard isContinuousConversationActive else { return }
        activeAgent = .esther
        voiceManager.speak(text: text, for: .esther)
    }

    /// Reads card descriptions sequentially. The next highlighted card is selected
    /// only when the previous spoken phrase has actually finished.
    public func speakWebsiteGuideSequence(
        _ texts: [String],
        onItemStart: @escaping (Int) -> Void,
        completion: @escaping () -> Void
    ) {
        ensureVoicePipelinePrepared()
        guard isContinuousConversationActive else {
            completion()
            return
        }
        activeAgent = .esther
        voiceManager.speakSequence(
            texts: texts,
            for: .esther,
            onItemStart: onItemStart,
            completion: completion
        )
    }

    /// Cancels only the current website narration, not the whole voice session.
    public func cancelWebsiteGuideSpeech() {
        guard isContinuousConversationActive else { return }
        voiceManager.stop()
        currentSpeakingText = nil
        isSpeaking = false
        if !isVoiceMicrophoneMuted && !AppleSpeechRecognizer.shared.isListening {
            AppleSpeechRecognizer.shared.startListening(
                autoFinalizeOnSilence: true,
                preserveActiveSpeech: true
            )
        }
    }

    public func toggleMicrophone(forceMuteToggle: Bool = false) {
        guard isContinuousConversationActive else { return }
        ensureVoicePipelinePrepared()
        haptics.buttonTap()

        // Ce bouton est un vrai interrupteur utilisateur. La capture peut
        // temporairement être arrêtée parce que Whisper charge ou transcrit :
        // isMicRunning seul ne permettait pas de savoir si elle était "allumée".
        let isVoiceStarting: Bool
        switch voiceStatus {
        case .starting, .processing, .error:
            isVoiceStarting = true
        default:
            isVoiceStarting = false
        }
        if isContinuousConversationActive && !isVoiceMicrophoneMuted &&
           (forceMuteToggle || !(isVoiceStarting && !isMicRunning)) {
            isVoiceMicrophoneMuted = true
            WhisperSpeechRecognizer.shared.stopListening()
            isMicRunning = false
            micInputLevel = 0
            voiceStatus = .idle
            return
        }

        isVoiceMicrophoneMuted = false
        AudioSessionManager.shared.restoreContinuousVoiceSessionIfNeeded()
        if WhisperService.shared.isTranscribing || WhisperService.shared.isModelLoading {
            voiceStatus = .starting
            scheduleVoiceListeningRecovery()
            return
        }
        WhisperSpeechRecognizer.shared.startListening(
            autoFinalizeOnSilence: true,
            preserveActiveSpeech: true
        )
        isMicRunning = WhisperSpeechRecognizer.shared.isListening
        voiceStatus = voiceManager.isSpeaking
            ? .speaking
            : (isMicRunning ? .listening(level: micInputLevel) : .starting)
    }

    private func startVoiceConversation() {
        ensureVoicePipelinePrepared()
        voiceSessionGeneration = UUID()
        voiceManager.stop()
        isContinuousConversationActive = true
        isVoiceMicrophoneMuted = false
        isBargeInMonitorActive = false
        voiceStatus = .starting
        AudioSessionManager.shared.beginContinuousVoiceSession()

        WhisperSpeechRecognizer.shared.startListening(
            autoFinalizeOnSilence: true,
            preserveActiveSpeech: true
        )
        isMicRunning = WhisperSpeechRecognizer.shared.isListening
        if isMicRunning {
            voiceStatus = .listening(level: 0.0)
        } else if WhisperService.shared.isModelLoading || WhisperService.shared.isTranscribing {
            scheduleVoiceListeningRecovery(after: 0.8)
        }
    }

    /// Coupe complètement le mode vocal et rend la session audio à iOS.
    /// Cette méthode doit être appelée à chaque fermeture de l'écran vocal,
    /// même si Sarah est en train de parler et que le micro est déjà arrêté.
    public func stopVoiceConversation(stopSpeech: Bool = true) {
        if isAvatarCallActive {
            isAvatarCallActive = false
            isAvatarCallExpanded = false
            avatarPiPError = false
            avatarPiP.stop()
        }
        didRequestVoiceStart = false
        isContinuousConversationActive = false
        voiceSessionGeneration = UUID()
        isVoiceMicrophoneMuted = false
        isBargeInMonitorActive = false

        // La session Watch a déjà arrêté les moteurs du chat avant d'activer sa sortie.
        // Réinitialiser l'état du chat sans désactiver l'AVAudioSession de Translate Live.
        let liveTranslation = LiveTranslationSession.shared
        if !liveTranslation.isActive || liveTranslation.microphoneSource != .watch {
            if stopSpeech {
                voiceManager.stop()
            }
            WhisperSpeechRecognizer.shared.stopListening()
            AudioSessionManager.shared.endContinuousVoiceSession()
        }

        isMicRunning = false
        micInputLevel = 0.0
        liveTranscriptionText = ""
        voiceStatus = .idle
    }
    
    public func speakMessage(_ text: String) {
        ensureVoicePipelinePrepared()
        haptics.buttonTap()
        voiceManager.speak(text: text, for: activeAgent)
    }
    
    public func toggleSpeechForMessage(_ text: String) {
        ensureVoicePipelinePrepared()
        haptics.buttonTap()
        if voiceManager.isSpeaking {
            voiceManager.stop()
        } else {
            voiceManager.speak(text: text, for: activeAgent)
        }
    }
    
    private var textRequestID: UUID?

    public func cancelCurrentGeneration() {
        textRequestID = nil
        pendingWebActivity = nil
        liveWebActivityID = nil
        bureauAgentCall = nil
        haptics.buttonTap()
        isTyping = false
        voiceStatus = .idle
        AIProgressiveScheduler.shared.cancelAllTasks()
    }

    static func assistedAction(_ request: String, now: Date = Date(), calendar: Calendar = .current) -> AssistanceRequest? {
        var raw = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let callerPrefixes = ["sarah, ", "sarah ", "dis moi sarah, ", "dis-moi sarah, "]
        for name in callerPrefixes {
            if let range = raw.range(of: name, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) {
                raw = String(raw[range.upperBound...])
                break
            }
        }
        let phrase = LiveTranslationCommand.normalize(raw)
        let words = Set(phrase.split(separator: " ").map { String($0) })
        func starts(_ values: [String]) -> Bool {
            values.contains { phrase == $0 || phrase.hasPrefix($0 + " ") }
        }
        if starts(["appelle", "appeler", "passe un appel", "telephone a", "peux tu appeler"]) {
            return AssistanceRequest(kind: .call)
        }
        if starts(["reveil", "alarme", "reveille moi", "programme", "mets", "regle", "cree",
                   "peux tu me mettre", "est ce que tu peux me mettre", "active", "je veux un reveil"]),
           !words.isDisjoint(with: ["reveil", "alarme", "reveille"]) {
            return AssistanceRequest(kind: .alarm, date: assistedAlarmDate(raw, now: now, calendar: calendar))
        }
        if starts(["envoie", "envoi", "ecris", "redige", "prepare", "partage", "va sur whatsapp", "ouvre whatsapp",
                   "peux tu envoyer", "peux tu preparer", "peux tu ecrire", "message", "sms"]),
           !words.isDisjoint(with: ["message", "sms", "imessage", "whatsapp"]) {
            let body = raw.firstIndex(of: ":").map {
                String(raw[raw.index(after: $0)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } ?? ""
            return AssistanceRequest(kind: words.contains("whatsapp") ? .whatsApp : .sms, text: String(body.prefix(3_000)))
        }
        let storePrefixes = ["cherche sur l’app store", "cherche sur l'app store", "trouve sur l’app store",
                             "trouve sur l'app store", "ouvre la fiche de", "va installer", "installe-moi",
                             "installe moi", "installe", "télécharge l'application", "télécharge l’application"]
        for prefix in storePrefixes {
            if let range = raw.range(of: prefix, options: [.anchored, .caseInsensitive, .diacriticInsensitive]),
               range.upperBound == raw.endIndex || raw[range.upperBound].isWhitespace {
                var query = String(raw[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                for boilerplate in ["l’application ", "l'application ", "l’app ", "l'app "] {
                    if let prefixRange = query.range(of: boilerplate, options: [.anchored, .caseInsensitive]) {
                        query = String(query[prefixRange.upperBound...])
                        break
                    }
                }
                if ["une application", "une app", "une nouvelle application"].contains(LiveTranslationCommand.normalize(query)) {
                    query = ""
                }
                return AssistanceRequest(kind: .appStore, text: String(query.prefix(160)))
            }
        }
        return ["aide mon iphone", "ouvre l assistance", "assistance", "accessibilite"].contains(phrase)
            ? AssistanceRequest(kind: .home) : nil
    }

    private static func assistedAlarmDate(_ request: String, now: Date, calendar: Calendar) -> Date? {
        let pattern = #"(?i)(?:^|[\sà])([01]?\d|2[0-3])\s*(?:(?:heures?|h|:)\s*([0-5]\d)?)(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)),
              let hours = Range(match.range(at: 1), in: request), let hour = Int(request[hours])
        else { return nil }
        let minute = Range(match.range(at: 2), in: request).flatMap { Int(request[$0]) } ?? 0
        let dateParts = DateComponents(hour: hour, minute: minute, second: 0)
        let tomorrow = LiveTranslationCommand.normalize(request).split(separator: " ").contains("demain")
        let start = tomorrow ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))?.addingTimeInterval(-1) : now
        guard let start else { return nil }
        return calendar.nextDate(after: start, matching: dateParts, matchingPolicy: .strict)
    }

    func stopAssistance() {
        pendingAssistanceID = nil
        assistanceRequest = nil
        stopVoiceConversation()
        isShowingVoiceOrbModal = false
        cancelCurrentGeneration()
    }

    static func isMotionDesignRequest(_ text: String) -> Bool {
        var phrase = LiveTranslationCommand.normalize(text)
        for name in ["dis moi sarah ", "dis a raphael ", "sarah ", "raphael "] where phrase.hasPrefix(name) {
            phrase.removeFirst(name.count)
            break
        }
        let invocations = ["motion design", "fais moi un motion design", "fais un motion design",
                           "cree un motion design", "cree moi un motion design",
                           "genere un motion design", "genere moi un motion design",
                           "ouvre motion design", "je veux creer un motion design",
                           "ouvre l atelier motion design", "peux tu faire un motion design",
                           "studio video", "ouvre le studio video", "doublage video",
                           "double cette video", "double ma video"]
        return invocations.contains { phrase == $0 || phrase.hasPrefix($0 + " ") }
    }


    var isCodingHandoffActive: Bool {
        guard let id = currentConversationId else { return false }
        return conversations.first(where: { $0.id == id })?.codeHandoff != nil
    }

    /// The chooser, not attachment content, grants the local handoff.
    func acceptStudioCodeAttachment(_ attachment: LAMStudioChatAttachment) {
        let task = LAMCodeHandoff(id: attachment.id, name: attachment.fileName,
                                  kind: attachment.kind.rawValue, excerpt: attachment.excerpt,
                                  isExcerpt: attachment.isExcerpt)
        switchToChat()
        isShowingBureau = false
        appendMessage(Message(content: "Fichier joint : " + task.name, isFromUser: true))
        guard let id = currentConversationId, let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].codeHandoff = task
        appendMessage(Message(content: "Je passe la main à Raphaël pour « " + task.name + " ».",
                              isFromUser: false, agentID: AgentType.sarah.rawValue))
        activeAgent = .esther
        appendMessage(Message(content: "J’ai le fichier. Dis-moi ce que tu veux que je modifie ou vérifie.",
                              isFromUser: false, agentID: AgentType.esther.rawValue))
    }

    private func sendCodingHandoffIfActive(_ text: String) -> Bool {
        guard let id = currentConversationId,
              let i = conversations.firstIndex(where: { $0.id == id }),
              let task = conversations[i].codeHandoff else { return false }
        if LAMCodeHandoff.userRequestsReturn(text) {
            cancelCurrentGeneration()
            appendMessage(Message(content: text, isFromUser: true))
            conversations[i].codeHandoff = nil
            activeAgent = .sarah
            appendMessage(Message(content: "Je reprends la conversation.", isFromUser: false,
                                  agentID: AgentType.sarah.rawValue))
            inputText = ""
            return true
        }
        guard !isTyping else { return true }
        inputText = ""
        activeAgent = .esther
        appendMessage(Message(content: text, isFromUser: true))
        guard let model = BackgroundModelDownloader.readyConversationModelURL else {
            appendMessage(Message(content: "Installe Sarah Engine pour que je puisse lire le fichier ici. Je garde la main sur ce projet.",
                                  isFromUser: false, agentID: AgentType.esther.rawValue))
            return true
        }
        let request = UUID()
        textRequestID = request
        isTyping = true
        voiceStatus = .processing
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.textRequestID == request, self.currentConversationId == id else { return }
            self.textRequestID = nil
            self.isTyping = false
            self.voiceStatus = .idle
            self.appendMessage(Message(content: "L’analyse a pris trop de temps. Tu peux réessayer : je garde la main.",
                                       isFromUser: false, agentID: AgentType.esther.rawValue))
        }
        let compact = model.lastPathComponent == LegacyBundledModel.basename + ".gguf"
        let prompt = task.prompt(instruction: text, compact: compact)
        QwenLocalCodeRuntime.shared.generate(modelURL: model, system: prompt.system, user: prompt.user,
                                             maxTokens: compact ? 110 : 245, compact: compact) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.currentConversationId == id, self.textRequestID == request,
                      let index = self.conversations.firstIndex(where: { $0.id == id }),
                      var current = self.conversations[index].codeHandoff, current.id == task.id else { return }
                self.textRequestID = nil
                self.isTyping = false
                self.voiceStatus = .idle
                guard let raw = try? result.get(), let response = LAMCodeHandoff.Reply.parse(raw) else {
                    self.appendMessage(Message(content: "Le moteur local n’a pas rendu de réponse exploitable. Rien n’a été modifié, et je reste sur ce projet.",
                                               isFromUser: false, agentID: AgentType.esther.rawValue))
                    return
                }
                current.lastInstruction = LAMCodeHandoff.prefix(text, bytes: 550)
                current.lastReply = LAMCodeHandoff.prefix(response.reply, bytes: 800)
                self.conversations[index].codeHandoff = response.phase == .finished ? nil : current
                self.appendMessage(Message(content: response.reply, isFromUser: false, agentID: AgentType.esther.rawValue))
                if self.isContinuousConversationActive {
                    self.voiceManager.speak(text: response.reply, for: .esther)
                }
                if response.phase == .finished {
                    self.activeAgent = .sarah
                    self.appendMessage(Message(content: "Raphaël a terminé. Je reprends la conversation ; son résultat reste ici.",
                                               isFromUser: false, agentID: AgentType.sarah.rawValue))
                }
            }
        }
        return true
    }

    // MARK: - Envoi de Message & Orchestration Multi-Agents
    
    public func sendMessage(_ explicitText: String? = nil) {
        sendMessage(explicitText, isSpokenInput: false)
    }

    private func sendMessage(_ explicitText: String?, isSpokenInput: Bool) {
        let text = (explicitText ?? inputText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if LAMChatQuickStart.answers(text) {
            LAMChatQuickStart.markPickerResolved()
            appendMessage(Message(content: text, isFromUser: true))
            inputText = ""
            let answer = LAMChatQuickStart.answer
            appendMessage(Message(content: answer, isFromUser: false, agentID: AgentType.sarah.rawValue))
            if isContinuousConversationActive {
                voiceManager.speak(text: answer, for: .sarah)
            }
            return
        }
        if sendCodingHandoffIfActive(text) { return }
        if let action = Self.assistedAction(text) {
            inputText = ""
            let shouldDismissVoice = isShowingVoiceOrbModal
            stopVoiceConversation()
            isShowingVoiceOrbModal = false
            pendingAssistanceID = action.id
            let conversation = currentConversationId
            DispatchQueue.main.asyncAfter(deadline: .now() + (shouldDismissVoice ? 0.4 : 0)) { [weak self] in
                guard let self, self.pendingAssistanceID == action.id else { return }
                self.pendingAssistanceID = nil
                guard self.currentConversationId == conversation,
                      UIApplication.shared.applicationState == .active else { return }
                self.assistanceRequest = action
            }
            return // Les brouillons et noms de contacts ne vont ni au modèle ni à l’historique.
        }

        aiService.syncHistoryFromMessages(messages)
        let userMessage = Message(content: text, isFromUser: true)
        appendMessage(userMessage)
        inputText = ""

        pendingWebActivity = nil
        liveWebActivityID = nil
        if #available(iOS 15.0, *), let query = SarahWebActivity.explicitQuery(text) {
            showWebActivity(query)
            return
        }

        // Commandes vocales et textuelles de traduction continue : priorité sur le LLM.
        // "Je comprends rien" active le mode hébreu → français demandé par l'utilisateur.
        let liveCommand = LiveTranslationCommand.normalize(text)
        let spontaneousPhrase = liveCommand.hasPrefix("mais ")
            ? String(liveCommand.dropFirst(5)) : liveCommand
        let confusionPhrases = [
            "je comprends rien", "je ne comprends rien",
            "je comprends pas", "je ne comprends pas",
            "je comprends rien a l hebreu", "je comprends pas ce qu il dit"
        ]
        let contextualHelp = isContinuousConversationActive &&
            confusionPhrases.contains(spontaneousPhrase)
        let opensWebsite = WebsiteBrief.shouldOpenBuilder(for: text)
        let canRoutePointTranslation = isShowingBureau && bureauWebsiteRequest == nil &&
            !isShowingWebsiteBuilder && !opensWebsite
        let chatPointTranslation = !isShowingBureau && !opensWebsite && !isShowingWebsiteBuilder
            ? BureauAgentCallCommand.pointTranslation(text) : nil
        let pointTranslation = canRoutePointTranslation ? BureauAgentCallCommand.pointTranslation(text) : nil
        let spokenActivation = isSpokenInput && isContinuousConversationActive &&
            pointTranslation == nil && chatPointTranslation?.word == nil && !opensWebsite &&
            LiveTranslationCommand.isSpokenFrenchActivationRequest(text)
        if LiveTranslationCommand.isActivationRequest(text) || spokenActivation || contextualHelp {
            bureauAgentCall = nil
            // Une commande "Translate Live" ouvre par défaut l'écoute HE → FR.
            // Le sélecteur de langues reste modifiable dans l'écran plein format.
            LiveTranslationSession.shared.setLanguages(
                LiveLanguagePair(sourceLanguage: "he", targetLanguage: "fr", isVoiceEnabled: true)
            )
            // Un seul moteur micro à la fois : on ferme Whisper/chat AVANT le plein écran.
            stopVoiceConversation()
            appendMessage(Message(
                content: "🌐 J'ouvre la traduction en direct : hébreu entendu, français affiché et lu. Autorise le micro si iOS le demande.",
                isFromUser: false
            ))
            isTyping = false
            voiceStatus = .idle
            SarahActionCoordinator.shared.dispatch(.openLiveTranslation)
            return
        }

        if let request = chatPointTranslation, let word = request.word {
            translatePointInChat(word, request: request)
            return
        }

        if #available(iOS 16.0, *), Self.isMotionDesignRequest(text) {
            bureauAgentCall = nil
            activeAgent = .esther // Raphaël, agent développeur.
            let dismissVoice = isShowingVoiceOrbModal
            stopVoiceConversation()
            isShowingVoiceOrbModal = false
            let reply = "🎬 Raphaël ouvre le Studio vidéo. Importe ta vidéo pour la doubler en français ou ajouter un titre et une voix off. Rien ne sera envoyé en ligne."
            appendMessage(Message(content: reply, isFromUser: false))
            let conversation = currentConversationId
            DispatchQueue.main.asyncAfter(deadline: .now() + (dismissVoice ? 0.4 : 0)) { [weak self] in
                guard let self, self.currentConversationId == conversation,
                      UIApplication.shared.applicationState == .active else { return }
                self.isShowingMotionDesign = true
            }
            return
        }

        if let end = officeMeetingEnd, end > Date() {
            let minutes = Int(ceil(end.timeIntervalSinceNow / 60))
            let notice = "⌛ Nous sommes en réunion. Reviens dans " + String(max(1, minutes)) + (minutes > 1 ? " minutes." : " minute.")
            activeAgent = .sarah
            appendMessage(Message(content: notice, isFromUser: false))
            if isContinuousConversationActive { speakMessage(notice) }
            return
        }

        if !opensWebsite, handleBureauAgentCall(text, pointTranslation: pointTranslation) { return }

        // Raphaël ouvre un vrai brief de création au lieu d'envoyer une réponse générique.
        // Le même parcours sert aussi à reprendre et améliorer la dernière maquette créée.
        if opensWebsite {
            bureauAgentCall = nil
            isShowingBureau = true
            let isRefinement = WebsiteBrief.isRefinementRequest(text)
                && VAICodeEngine.shared.currentWebProjectHTML() != nil
            websiteBuildRequest = WebsiteBuildRequest(instruction: text, isRefinement: isRefinement)
            bureauWebsiteRequest = BureauWebsiteRequest(messageID: userMessage.id, text: text)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                activeAgent = .esther
            }
            let guidance = isRefinement
                ? "💻 **Raphaël** — On reprend ta maquette. Je vais te poser quelques questions pour préparer une version améliorée."
                : "💻 **Raphaël** — Parfait. Je vais te poser quelques questions rapides, puis je génère le site à partir de tes réponses. Aucun site par défaut ne sera utilisé."
            appendMessage(Message(content: guidance, isFromUser: false))
            voiceStatus = .idle
            isTyping = false
            return
        }
        
        isTyping = true
        voiceStatus = .processing
        
        // Routage intelligent vers l'un des 4 agents (Sarah, Tom, Raphaël, Yohan) avec préservation du contexte
        let currentSelectedAgent = activeAgent
        let responseConversationID = currentConversationId
        let requestID = UUID()
        textRequestID = requestID
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.textRequestID == requestID, self.currentConversationId == responseConversationID else { return }
            self.textRequestID = nil
            self.isTyping = false
            self.voiceStatus = .idle
            self.appendMessage(Message(content: "La réponse a pris trop de temps. Vérifie que Sarah Engine est installé et réessaie.", isFromUser: false))
        }
        multiAgentCoordinator.routeAndProcess(query: text, currentAgent: currentSelectedAgent) { [weak self] response in
            guard let self = self else { return }
            
            DispatchQueue.main.async {
                // Une réponse calculée pour une ancienne discussion ne doit jamais réapparaître
                // dans un nouveau chat après un redémarrage, un archivage ou un changement de fil.
                guard self.currentConversationId == responseConversationID, self.textRequestID == requestID else { return }
                self.textRequestID = nil
                // Basculer l'agent actif selon la décision de routage / passation de main
                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                    self.activeAgent = response.agent
                }
                
                let rawText = response.text.isEmpty
                    ? "Je n’ai pas réussi à produire une réponse. Tu peux réessayer."
                    : response.text
                // Évite les retours Windows, espaces incohérents et entités HTML
                // visibles dans les bulles sans altérer les langues non latines.
                var responseContent = rawText.decodingHTMLEntities()
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if response.openStudio, response.generatedCode != nil {
                    responseContent += "\n\n🧩 La prévisualisation est prête. Ouvrir le Studio"
                }
                let aiMessage = Message(content: responseContent, isFromUser: false, placeCard: response.placeCard)
                self.appendMessage(aiMessage)
                // En conversation vocale, l'utilisateur doit VOIR la petite
                // carte MapKit sans chercher derrière le grand écran vocal.
                // Fermer uniquement la feuille garde le micro et la parole actifs.
                if response.placeCard != nil && self.isShowingVoiceOrbModal {
                    self.isShowingVoiceOrbModal = false
                }
                self.isTyping = false
                self.voiceStatus = self.isContinuousConversationActive ? .processing : .idle
                
                // Enregistrer l'échange pour maintenir le fil contextuel (mémoire court terme)
                self.aiService.recordExchange(userText: text, assistantResponse: responseContent)
                SemanticMemoryIndex.shared.indexExchange(userText: text, assistantText: responseContent, topicType: response.agent.rawValue)
                
                // Si Raphaël a généré du code, il prépare le studio mais ne l'ouvre jamais
                // de force. L'utilisateur reste dans le chat et choisit lui-même d'ouvrir le rendu.
                if let code = response.generatedCode {
                    self.vaiCurrentCode = code
                }
                
                let shouldSpeakAutomatically = self.isContinuousConversationActive
                if shouldSpeakAutomatically {
                    if let transitionPart = response.handoffSarahTransition,
                       let agentPart = response.handoffAgentGreeting {
                        let src = response.handoffSourceAgent ?? .sarah
                        self.voiceManager.speakHandoff(
                            transitionText: transitionPart.decodingHTMLEntities(),
                            sourceAgent: src,
                            agentGreeting: agentPart.decodingHTMLEntities(),
                            targetAgent: response.agent
                        )
                    } else {
                        let spoken = (response.spokenText.isEmpty ? responseContent : response.spokenText)
                            .decodingHTMLEntities()
                        self.voiceManager.speak(text: spoken, for: response.agent)
                    }
                }
            }
        }
    }

    private func translatePointInChat(_ word: String, request: BureauAgentCallCommand.PointTranslation) {
        bureauAgentCall = nil
        let requestID = UUID()
        let conversation = currentConversationId
        let voiceToken = bureauAgentChatVoiceToken()
        let target = request.target.flatMap { TranslationEngine.TargetLanguage(rawValue: $0.rawValue) }
        textRequestID = requestID
        isTyping = true
        voiceStatus = isContinuousConversationActive ? .processing : .idle
        Task { [weak self] in
            let result = await BureauAgentChatLocal.translate(
                word, preferredTarget: target, preferredSource: request.source?.rawValue
            )
            guard let self, self.textRequestID == requestID, self.currentConversationId == conversation else { return }
            self.textRequestID = nil
            self.isTyping = false
            self.voiceStatus = .idle
            self.activeAgent = .yohan
            self.appendMessage(Message(content: result.display + result.attribution, isFromUser: false,
                                       agentID: AgentType.yohan.rawValue))
            self.speakBureauAgentChatReply(result.spoken, as: .yohan, token: voiceToken)
        }
    }

    /// Un appel est une interaction locale du bureau, pas un appel téléphonique.
    /// Les commandes explicites Translate Live ont déjà été filtrées avant ce point.
    private func handleBureauAgentCall(
        _ text: String, pointTranslation: BureauAgentCallCommand.PointTranslation?
    ) -> Bool {
        guard let conversationID = currentConversationId else { return false }

        let relayedWord = isShowingBureau ? BureauAgentCallCommand.relayedWord(text) : nil
        let inlineWord = relayedWord ?? pointTranslation?.word
        let pendingCall = bureauAgentCall
        let carriedTarget = pendingCall?.conversationID == conversationID && pendingCall?.stage == .awaitingWord
            ? pendingCall?.preferredTarget : nil
        let isNewCall = isShowingBureau &&
            (pointTranslation != nil || relayedWord != nil || BureauAgentCallCommand.startsYohanCall(text))
        if isNewCall {
            let availability = officeEvent(for: .yohan)
            let visitsSarah = availability == nil && !isTyping && !isSpeaking && bureauWebsiteRequest == nil
            textRequestID = nil
            isTyping = false
            if let availability, !availability.remotelyAvailable {
                bureauAgentCall = nil
                let notice = "Yohan est malade et indisponible aujourd’hui. Aucun appel n’a été lancé."
                appendMessage(Message(content: notice, isFromUser: false, agentID: AgentType.sarah.rawValue))
                voiceStatus = .idle
                if isContinuousConversationActive && !isVoiceMicrophoneMuted {
                    voiceManager.speak(text: notice, for: .sarah)
                }
                return true
            }
            let chosenTarget = pointTranslation?.target ?? carriedTarget
            bureauAgentCall = BureauAgentCall(
                id: UUID(), conversationID: conversationID,
                voiceSession: isContinuousConversationActive ? voiceSessionGeneration : nil,
                visitsSarah: visitsSarah, remote: availability != nil,
                preferredTarget: chosenTarget, stage: .awaitingWord
            )
            if let availability {
                appendMessage(Message(content: "Yohan : " + availability.explanation,
                                      isFromUser: false, agentID: AgentType.sarah.rawValue))
            } else if !visitsSarah {
                appendMessage(Message(content: "Désolé, appelez-moi.", isFromUser: false,
                                      agentID: AgentType.yohan.rawValue))
            }
            let language = chosenTarget.flatMap { TranslationEngine.TargetLanguage(rawValue: $0.rawValue) }
            let question = language.map { "Quel mot veux-tu traduire en \($0.displayNameFr.lowercased()) ?" }
                ?? "Quel mot veux-tu traduire ?"
            let prompt = visitsSarah ? "Yohan, viens m’aider. " + question
                                     : "J’appelle Yohan en audio. " + question
            appendMessage(Message(
                content: inlineWord.map { "Yohan, traduis « \($0) »." } ?? prompt,
                isFromUser: false, agentID: AgentType.sarah.rawValue
            ))
            if inlineWord == nil, isContinuousConversationActive && !isVoiceMicrophoneMuted {
                // Réutiliser la parole dans la session explicitement ouverte, sans démarrer le micro.
                voiceManager.speak(text: prompt, for: .sarah)
            } else {
                voiceStatus = .idle
            }
            if inlineWord == nil { return true }
        }

        guard var call = bureauAgentCall, call.conversationID == conversationID else { return false }
        if case .answered = call.stage {
            bureauAgentCall = nil
            return false
        }
        if let availability = officeEvent(for: .yohan), !availability.remotelyAvailable {
            bureauAgentCall = nil
            isTyping = false
            voiceStatus = .idle
            appendMessage(Message(content: "Yohan n’est plus disponible. Aucun appel n’a été lancé.",
                                  isFromUser: false, agentID: AgentType.sarah.rawValue))
            return true
        }
        if BureauAgentCallCommand.cancelsCall(text) {
            bureauAgentCall = nil
            isTyping = false
            appendMessage(Message(content: "Appel à Yohan terminé.", isFromUser: false,
                                  agentID: AgentType.sarah.rawValue))
            voiceStatus = .idle
            return true
        }

        let payload = inlineWord ?? text
        let intent = TranslationEngine.shared.parseTranslationIntent(input: payload)
        guard call.stage == .awaitingWord, intent != nil || inlineWord != nil ||
              BureauAgentCallCommand.pointWord(payload) != nil else {
            // Une nouvelle demande n’est pas transformée silencieusement en texte à traduire.
            bureauAgentCall = nil
            return false
        }
        let bare = payload.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        call.deskInput = bare
        call.stage = .translating(bare)
        bureauAgentCall = call
        isTyping = true
        voiceStatus = isContinuousConversationActive ? .processing : .idle
        let callID = call.id
        let originalVoiceSession = call.voiceSession
        let preferredTarget = call.preferredTarget.flatMap { TranslationEngine.TargetLanguage(rawValue: $0.rawValue) }
        Task { [weak self] in
            let result: BureauAgentChatLocal.Translation
            if let preferredTarget {
                result = await BureauAgentChatLocal.translate(
                    payload, preferredTarget: preferredTarget, preferredSource: pointTranslation?.source?.rawValue
                )
            } else {
                result = await BureauAgentChatLocal.translate(payload)
            }
            guard let self, self.currentConversationId == conversationID,
                  var current = self.bureauAgentCall, current.id == callID else { return }
            let reply = Message(content: result.display + result.attribution,
                                isFromUser: false, agentID: AgentType.yohan.rawValue)
            current.deskOutput = result.spoken
            current.stage = .answered(replyID: reply.id, text: result.display)
            self.bureauAgentCall = current
            self.appendMessage(reply)
            self.isTyping = false
            self.voiceStatus = .idle
            if self.isContinuousConversationActive, !self.isVoiceMicrophoneMuted,
               originalVoiceSession == self.voiceSessionGeneration {
                self.voiceManager.speakHandoff(
                    transitionText: "Yohan, que veut dire « \(bare) » ?",
                    sourceAgent: .sarah, agentGreeting: result.spoken, targetAgent: .yohan
                )
            }
        }
        return true
    }

    func bureauAgentChatVoiceToken() -> UUID? {
        isContinuousConversationActive && !isVoiceMicrophoneMuted ? voiceSessionGeneration : nil
    }

    func speakBureauAgentChatReply(_ text: String, as agent: AgentType, token: UUID?) {
        guard let token, token == bureauAgentChatVoiceToken() else { return }
        voiceManager.speak(text: text, for: agent)
    }

    /// Génère le site uniquement avec le véritable pipeline de modèles de code.
    /// L'ancien faux chemin « modèle local téléchargé -> réponse déterministe » est supprimé.
    public func completeWebsiteBrief(_ brief: WebsiteBrief) {
        let request = websiteBuildRequest
        let isRefinement = request?.isRefinement == true
        activeAgent = .esther
        cancelWebsiteBrief()
        isTyping = true
        voiceStatus = .processing

        let generationID = UUID()
        websiteGenerationID = generationID
        let prompt = realWebsitePrompt(for: brief, instruction: request?.instruction, isRefinement: isRefinement)

        appendMessage(Message(
            content: "💻 **Raphaël · génération réelle en cours**\n\nJe transmets ton brief au moteur de code. Aucun dashboard, aucune page type et aucun asset de secours ne seront utilisés.",
            isFromUser: false
        ))

        if isContinuousConversationActive {
            speakWebsiteGuide("J'ai tout le brief. Je lance le vrai moteur de code. Tu peux continuer à me parler et m'interrompre.")
        }

        VAICodeEngine.shared.buildAndTestWebsite(prompt: prompt, refinesExisting: isRefinement) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.websiteGenerationID == generationID else { return }
                self.isTyping = false
                self.voiceStatus = self.isContinuousConversationActive ? .processing : .idle

                switch result {
                case .success(let build):
                    self.vaiCurrentCode = build.html
                    self.websiteDraft = brief

                    let audit = build.browserAudit?.details ?? "WebKit validé"
                    let passedChecks = build.staticAudit.passedChecks.joined(separator: " · ")
                    let warnings = build.staticAudit.warnings.isEmpty
                        ? "aucun avertissement"
                        : build.staticAudit.warnings.joined(separator: " · ")
                    let runtime = build.usedRemoteModels ? "moteur de code configuré" : "moteur IA local"
                    let pipelineDescription = build.usedRemoteModels
                        ? "Pipeline : architecture → code → relecture qualité → WebKit"
                        : "Pipeline : code IA local → relecture qualité → WebKit"
                    self.appendMessage(Message(
                        content: "💻 **Raphaël · site généré et contrôlé**\n\n**\(brief.name)** est prêt. \(pipelineDescription) → réparations automatiques si nécessaire.\n\nMoteur : \(runtime)\nContrôle navigateur : \(audit)\nContrôles statiques : \(passedChecks)\nAvertissements : \(warnings)\nRévision : #\(build.revision)\n\n🧩 Ouvrir le Studio",
                        isFromUser: false
                    ))

                    if self.isContinuousConversationActive {
                        self.voiceManager.speak(
                            text: "Le site \(brief.name) est réellement généré et vérifié. Tu peux ouvrir le Studio ou me demander de le modifier.",
                            for: .esther
                        )
                    }

                case .failure(let error):
                    self.appendMessage(Message(
                        content: "💻 **Raphaël · contrôle qualité non validé**\n\n\(error.localizedDescription)\n\nAucun faux site n'a été créé à la place.",
                        isFromUser: false
                    ))
                    if self.isContinuousConversationActive {
                        self.voiceManager.speak(
                            text: "La génération ou son contrôle qualité n'a pas abouti. Je n'ai pas remplacé le résultat par un faux site. Tu peux réessayer ou préciser le brief.",
                            for: .esther
                        )
                    }
                }
            }
        }
    }

    private func realWebsitePrompt(for brief: WebsiteBrief, instruction: String?, isRefinement: Bool) -> String {
        let sectionList = brief.sections.joined(separator: ", ")
        let operation = isRefinement
            ? "MODIFICATION : repars du projet existant, conserve les fonctions valides et applique ce nouveau brief sans régression."
            : "NOUVEAU PROJET : conçois le produit, son contenu et son interface depuis zéro."

        let domainRequirements: String
        switch brief.category {
        case "E-commerce":
            domainRequirements = "Catalogue crédible, filtres/recherche utiles, fiche produit ou détail, panier local réellement interactif avec localStorage. Aucun faux paiement ni faux stock serveur."
        case "Restaurant":
            domainRequirements = "Menu réellement lisible avec catégories/prix, informations pratiques et réservation locale avec validation. Ne prétends pas confirmer une table sur un serveur."
        case "Voyage":
            domainRequirements = "Destinations/contenus crédibles, recherche ou filtres locaux si pertinents, itinéraires ou cartes éditoriales. Aucune fausse disponibilité temps réel."
        case "Portfolio":
            domainRequirements = "Projets détaillés, navigation vers les réalisations, filtres ou modales si utiles, présentation personnelle crédible et contact local."
        case "Entreprise":
            domainRequirements = "Proposition de valeur claire, services, preuves/confiance honnêtes, équipe ou méthode si pertinent, contact avec validation locale."
        case "Événement":
            domainRequirements = "Programme, horaires, intervenants ou lieux, inscription locale avec états clairs. Aucun faux billet ou paiement serveur."
        case "SaaS / App":
            domainRequirements = "Hero produit, fonctionnalités concrètes, démonstration interactive locale si possible, tarifs si demandés, FAQ et CTA cohérents. Aucun faux compte cloud."
        case "Blog / média":
            domainRequirements = "Accueil éditorial, cartes d'articles crédibles, catégories/tags, recherche locale et lecture structurée. Aucun faux flux d'actualité temps réel."
        case "Association":
            domainRequirements = "Mission, actions, événements/projets, équipe ou bénévolat, contact/adhésion locale. Ne simule pas de don ou paiement réel."
        default:
            domainRequirements = "Choisis les interactions et composants qui servent réellement l'objectif, sans ajouter de fonctions décoratives inutiles."
        }

        return """
        \(operation)

        DEMANDE ORIGINALE DE L'UTILISATEUR
        \(instruction ?? "Utilise les choix saisis dans le brief ci-dessous.")
        Garde les détails de cette demande, complétés par les choix confirmés dans le brief.

        BRIEF PRODUIT
        Type : \(brief.category)
        Nom : \(brief.name)
        Objectif : \(brief.purpose)
        Public : \(brief.audience)
        Direction graphique : \(brief.visualStyle)
        Accent : \(brief.accent)
        Sections demandées : \(sectionList)
        Exigences métier : \(domainRequirements)

        CONTRAT DE LIVRAISON
        - Produis un vrai site spécifique au brief, avec une identité visuelle cohérente et du contenu rédigé pour ce public.
        - Retourne un seul index.html autonome avec HTML, CSS et JavaScript intégrés.
        - Mobile-first : 320/390 px, tablette et desktop. Aucun débordement horizontal.
        - Structure sémantique, un seul H1, navigation claire, sections demandées réellement remplies et footer utile.
        - Tous les boutons, menus, filtres, formulaires, accordéons, onglets, modales et liens visibles doivent avoir un comportement réel.
        - Les formulaires valident localement et montrent les états erreur/succès. N'invente jamais un backend.
        - Utilise localStorage pour les fonctions locales persistantes lorsque c'est pertinent.
        - Aucun lorem ipsum, Produit 01, Offre 01, TODO, bouton mort, faux lien ou contenu placeholder.
        - Aucun CDN, police distante, script distant, image distante, logo de marque, asset propriétaire ou URL d'image factice.
        - Les styles nommés sont des inspirations de principes graphiques, jamais des copies de marques.
        - Accessibilité réelle : contrastes, focus visible, labels de formulaires, alt, aria quand nécessaire, reduced motion.
        - Le rendu doit fonctionner hors ligne dans WKWebView.
        - Avant livraison, relis le contenu, vérifie toutes les interactions et corrige les incohérences.
        """
    }

    @available(iOS 15.0, *)
    private func showWebActivity(_ query: String) {
        guard !query.isEmpty else {
            textRequestID = nil
            isTyping = false
            voiceStatus = .idle
            appendMessage(Message(content: "Qu’est-ce que tu veux chercher sur Internet ?", isFromUser: false,
                                  agentID: AgentType.sarah.rawValue))
            return
        }
        let request = UUID()
        let conversation = currentConversationId
        textRequestID = request
        liveWebActivityID = request
        pendingWebActivity = WebSearchService.shared.pendingChatActivity(query: query)
        isTyping = true
        voiceStatus = .processing
        Task { @MainActor [weak self] in
            let result = await WebSearchService.shared.activity(for: query)
            guard let self, self.textRequestID == request, self.currentConversationId == conversation else { return }
            self.pendingWebActivity = nil
            self.textRequestID = nil
            self.isTyping = false
            self.voiceStatus = .idle
            self.appendMessage(Message(id: request, content: "", isFromUser: false, webActivity: result,
                                       agentID: AgentType.sarah.rawValue))
        }
    }

    private func appendMessage(_ msg: Message) {
        ensureConversation(withFirstMessage: msg.content)
        var attributed = msg
        if !attributed.isFromUser && attributed.agentID == nil { attributed.agentID = activeAgent.rawValue }
        messages.append(attributed)
        persistCurrentState()
        
        let convId = currentConversationId?.uuidString ?? UUID().uuidString
        let persisted = SQLiteChatDatabase.PersistedMessage(
            id: msg.id.uuidString,
            conversationId: convId,
            agentId: attributed.agentID ?? activeAgent.rawValue,
            sender: msg.isFromUser ? "user" : "assistant",
            content: msg.content,
            timestamp: Int64(msg.timestamp.timeIntervalSince1970 * 1000),
            isAudio: false
        )
        SQLiteChatDatabase.shared.insertMessage(persisted)
    }
    
    private func ensureConversation(withFirstMessage text: String) {
        if currentConversationId == nil || !conversations.contains(where: { $0.id == currentConversationId }) {
            let title = aiService.generateSmartTitle(from: text)
            let newConv = Conversation(title: title)
            conversations.insert(newConv, at: 0)
            currentConversationId = newConv.id
        }
    }
    
    public func introduceSarah() {
        ensureVoicePipelinePrepared()
        haptics.buttonTap()
        let introText = "Bonjour ! 👋 Je suis Sarah, votre agent pilote. À mes côtés se trouvent Tom (Histoire & Géopolitique), Raphaël (Développeur & Code) et Yohan (Traducteur Français ⇄ Hébreu). Que pouvons-nous faire pour vous ?"
        let aiMessage = Message(content: introText, isFromUser: false)
        appendMessage(aiMessage)
        voiceManager.speak(text: introText, for: .sarah)
    }
    
    public func saveVoiceSettings(rate: Float, pitch: Float, vadSensitivity: Float) {
        var state = storageService.loadState()
        state.voiceSettings.speechRate = rate
        state.voiceSettings.speechPitch = pitch
        state.voiceSettings.vadSensitivity = vadSensitivity
        storageService.saveState(state)
    }
}

// MARK: - Gestion de Mémoire & Memory Vault
@available(iOS 14.0, *)
extension ChatViewModel {
    public func clearAllLearnedMemories() {
        storageService.clearAllMemories()
    }
    
    public func speakLearnedResponse(text: String) {
        TTSManager.shared.speak(text: text)
    }
    
    public func deleteLearnedMemory(trigger: String) {
        storageService.deleteMemory(forTrigger: trigger)
    }
    
    public func addLearnedMemory(trigger: String, response: String) {
        storageService.saveMemory(trigger: trigger, response: response)
    }
}

