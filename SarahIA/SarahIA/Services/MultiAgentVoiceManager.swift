import Foundation
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Gestionnaire Audio & Voix système Apple Multi-Agents
public final class AgentVoiceManager: NSObject, AVSpeechSynthesizerDelegate {
    public static let shared = AgentVoiceManager()
    static let systemVoiceListDidChange = Notification.Name("SarahSystemVoiceListDidChange")
    
    private let synthesizer = AVSpeechSynthesizer()
    public private(set) var currentSpokenText: String = ""
    
    public var onSpeechStarted: (() -> Void)?
    public var onSpeechFinished: (() -> Void)?
    private var pendingSpeechBlock: (() -> Void)? = nil

    private var websiteGuideSequenceTexts: [String] = []
    private var websiteGuideSequenceAgent: AgentType? = nil
    private var websiteGuideSequenceIndex: Int = 0
    private var websiteGuideItemStarted: ((Int) -> Void)? = nil
    private var websiteGuideCompletion: (() -> Void)? = nil
    private var isWebsiteGuideSequenceActive = false
    private var suppressNextCancelCallback = false
    
    // Cache des voix système disponibles pour les agents.
    private var agentVoices: [AgentType: AVSpeechSynthesisVoice] = [:]
    
    public override init() {
        super.init()
        synthesizer.delegate = self
        resolveAllDistinctVoices()

        #if canImport(UIKit)
        // La voix peut être modifiée dans Réglages pendant que Sarah est en
        // arrière-plan. Au retour dans l'app, on relit la sélection système
        // pour les prochaines réponses.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshSystemVoiceSelection),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        if #available(iOS 17.0, *) {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(availableSystemVoicesDidChange),
                name: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
                object: nil
            )
        }
        #endif
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Vide le cache afin de relire les voix actuellement disponibles sur l'iPhone.
    @objc public func refreshSystemVoiceSelection() {
        agentVoices.removeAll()
        resolveAllDistinctVoices()
        NotificationCenter.default.post(name: Self.systemVoiceListDidChange, object: nil)
    }

    @objc private func availableSystemVoicesDidChange() {
        DispatchQueue.main.async { [weak self] in self?.refreshSystemVoiceSelection() }
    }
    
    /// Choisit uniquement des voix énumérées par l’API publique d’Apple.
    /// Les choix manuels passent avant l’attribution automatique, y compris pour Sarah.
    private func resolveAllDistinctVoices() {
        let frenchVoices = installedFrenchVoices()
        let byIdentifier = Dictionary(frenchVoices.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        let orderedAgents: [AgentType] = [.sarah, .nathan, .esther, .tom, .yohan, .ethel]
        var usedIdentifiers = Set<String>()

        for agent in orderedAgents {
            guard let identifier = chosenVoiceIdentifier(for: agent),
                  let chosen = byIdentifier[identifier] else { continue }
            agentVoices[agent] = chosen
            usedIdentifiers.insert(chosen.identifier)
        }

        for agent in orderedAgents where agentVoices[agent] == nil {
            let wantsFemale = agent == .sarah || agent == .ethel
            let gender: AVSpeechSynthesisVoiceGender = wantsFemale ? .female : .male
            // Sarah privilégie le français du Canada ; les autres agents, la France.
            let locale = agent == .sarah ? "fr-CA" : "fr-FR"
            let localeCode = normalizedLanguageCode(locale)
            let selected = frenchVoices.min { lhs, rhs in
                func rank(_ voice: AVSpeechSynthesisVoice) -> (Int, Int, Int, Int) {
                    let genderRank = voice.gender == gender ? 0 : (voice.gender == .unspecified ? 1 : 2)
                    return (genderRank,
                            normalizedLanguageCode(voice.language) == localeCode ? 0 : 1,
                            -Int(voice.quality.rawValue),
                            usedIdentifiers.contains(voice.identifier) ? 1 : 0)
                }
                return rank(lhs) < rank(rhs)
            }
            let voice = selected
                ?? AVSpeechSynthesisVoice(language: locale)
                ?? AVSpeechSynthesisVoice(language: "fr-FR")
                ?? AVSpeechSynthesisVoice()
            agentVoices[agent] = voice
            usedIdentifiers.insert(voice.identifier)
        }
    }

    // MARK: - Choix de voix par agent (Réglages › Voix et parole)

    private static func choiceKey(for agent: AgentType) -> String { "sarah.voice.choice." + agent.rawValue }

    /// Identifiant de la voix choisie à la main pour cet agent, ou nil si « Automatique ».
    public func chosenVoiceIdentifier(for agent: AgentType) -> String? {
        UserDefaults.standard.string(forKey: Self.choiceKey(for: agent))
    }

    /// Enregistre la voix choisie (nil = revenir au choix automatique) et l'applique tout de suite.
    @discardableResult
    public func setChosenVoice(_ identifier: String?, for agent: AgentType) -> Bool {
        if let identifier {
            guard installedFrenchVoices().contains(where: { $0.identifier == identifier }) else { return false }
            UserDefaults.standard.set(identifier, forKey: Self.choiceKey(for: agent))
        } else {
            UserDefaults.standard.removeObject(forKey: Self.choiceKey(for: agent))
        }
        refreshSystemVoiceSelection()
        return true
    }

    /// Toutes les voix françaises installées sur l'iPhone (France, Canada, Belgique, Suisse),
    /// y compris les voix Siri qu'Apple met à disposition des apps. Les meilleures qualités d'abord.
    /// Pour en avoir plus : Réglages iPhone › Accessibilité › Contenu énoncé › Voix › Français.
    public func installedFrenchVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter {
                let language = normalizedLanguageCode($0.language)
                return (language == "fr" || language.hasPrefix("fr-")) && !Self.isNoveltyVoice($0)
            }
            .sorted {
                if $0.quality.rawValue != $1.quality.rawValue { return $0.quality.rawValue > $1.quality.rawValue }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    /// Fait écouter le timbre Apple sans transformer sa hauteur ou son débit.
    public func preview(voiceIdentifier: String, for _: AgentType, text: String) {
        guard let voice = installedFrenchVoices().first(where: { $0.identifier == voiceIdentifier }) else { return }
        stop()
        pendingSpeechBlock = nil
        AudioSessionManager.shared.configurePlaybackSession()
        let utterance = makeUtterance(text: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        currentSpokenText = text
        synthesizer.speak(utterance)
    }

    private func normalizedLanguageCode(_ language: String) -> String {
        language
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
    }

    /// Voix « gadget » d'iOS (Eloquence et voix amusantes) : robotiques, jamais utilisées pour les agents.
    static func isNoveltyVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        if #available(iOS 17.0, macOS 14.0, *) {
            if voice.voiceTraits.contains(.isNoveltyVoice) || voice.voiceTraits.contains(.isPersonalVoice) {
                return true
            }
        }
        let fingerprint = (voice.name + " " + voice.identifier).lowercased()
        let novelty = ["eloquence", "grandma", "grandpa", "eddy", "flo", "reed", "rocko", "sandy", "shelley",
                       "novelty", "bubbles", "bells", "boing", "jester", "organ", "whisper", "zarvox", "trinoids",
                       "superstar", "wobble", "bahh", "albert", "cellos", "deranged", "hysterical", "bad news", "good news"]
        let words = Set(fingerprint.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        return novelty.contains { $0.contains(" ") ? fingerprint.contains($0) : words.contains($0) }
    }

    /// Même voix choisie dans les réglages pour tous les écrans de Sarah.
    public func getSarahVoice() -> AVSpeechSynthesisVoice {
        if let voice = agentVoices[.sarah] { return voice }
        resolveAllDistinctVoices()
        return agentVoices[.sarah] ?? AVSpeechSynthesisVoice(language: "fr-CA") ?? AVSpeechSynthesisVoice()
    }

    /// Résout la voix de synthèse Apple associée à l'agent.
    /// Le nom historique est conservé pour compatibilité ; une app tierce n'a pas
    /// d'API publique pour lire l'identifiant interne de la voix de l'assistant Siri.
    public func getSiriVoice(for agent: AgentPersona) -> AVSpeechSynthesisVoice? {
        if let cached = agentVoices[agent] {
            return cached
        }
        resolveAllDistinctVoices()
        if agent == .sarah { return getSarahVoice() }
        return agentVoices[agent] ?? AVSpeechSynthesisVoice(language: "fr-FR")
    }
    
    public func getVoice(for agent: AgentPersona) -> AVSpeechSynthesisVoice {
        return getSiriVoice(for: agent) ?? AVSpeechSynthesisVoice(language: "fr-FR") ?? AVSpeechSynthesisVoice()
    }

    /// Nettoyage du texte sans modifier les noms visibles dans l'interface.
    public func cleanTextForSpeech(_ text: String) -> String {
        text
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "—", with: "")
            .replacingOccurrences(of: "•", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Crée une énonciation Apple dont le texte reste inchangé, mais dont les
    /// noms propres portent une notation IPA. Cela évite que le synthétiseur
    /// écorche les noms sans afficher une orthographe phonétique à l'utilisateur.
    public func makeUtterance(text: String) -> AVSpeechUtterance {
        let cleaned = cleanTextForSpeech(text)
        let attributedText = NSMutableAttributedString(string: cleaned)

        let pronunciations: [(spellings: [String], ipa: String)] = [
            (["Sarah", "Sara"], "sa.ʁa"),
            (["Nathan"], "na.tan"),
            (["Raphaël", "Raphael"], "ʁa.fa.ɛl"),
            (["Esther"], "ɛs.tɛʁ"),
            (["Tom"], "tɔm"),
            (["Yoann", "Yohan", "Yoan", "Yohann"], "jo.an"),
            (["Ethel"], "e.tɛl")
        ]

        for pronunciation in pronunciations {
            for spelling in pronunciation.spellings {
                let pattern = "(?<![\\p{L}\\p{N}])" +
                    NSRegularExpression.escapedPattern(for: spelling) +
                    "(?![\\p{L}\\p{N}])"
                guard let expression = try? NSRegularExpression(
                    pattern: pattern,
                    options: [.caseInsensitive]
                ) else { continue }

                let range = NSRange(cleaned.startIndex..., in: cleaned)
                for match in expression.matches(in: cleaned, range: range) {
                    attributedText.addAttribute(
                        NSAttributedString.Key(AVSpeechSynthesisIPANotationAttribute),
                        value: pronunciation.ipa,
                        range: match.range
                    )
                }
            }
        }

        return AVSpeechUtterance(attributedString: attributedText)
    }
    
    private func clearWebsiteGuideSequence() {
        websiteGuideSequenceTexts = []
        websiteGuideSequenceAgent = nil
        websiteGuideSequenceIndex = 0
        websiteGuideItemStarted = nil
        websiteGuideCompletion = nil
        isWebsiteGuideSequenceActive = false
    }

    private func stopForWebsiteGuideReplacement() {
        pendingSpeechBlock = nil
        clearWebsiteGuideSequence()
        if synthesizer.isSpeaking {
            suppressNextCancelCallback = true
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func websiteGuideUtterance(text: String, agent: AgentType) -> AVSpeechUtterance {
        let utterance = makeUtterance(text: text)
        utterance.voice = getSiriVoice(for: agent)
        switch agent {
        case .sarah:
            utterance.pitchMultiplier = 1.05
            utterance.rate = 0.51
        case .nathan:
            utterance.pitchMultiplier = 0.95
            utterance.rate = 0.53
        case .esther:
            utterance.pitchMultiplier = 1.12
            utterance.rate = 0.49
        case .tom:
            utterance.pitchMultiplier = 0.84
            utterance.rate = 0.46
        case .yohan:
            utterance.pitchMultiplier = 0.91
            utterance.rate = 0.50
        case .ethel:
            utterance.pitchMultiplier = 1.18
            utterance.rate = 0.48
        }
        return utterance
    }

    private func speakNextWebsiteGuideItem() {
        guard isWebsiteGuideSequenceActive,
              let agent = websiteGuideSequenceAgent,
              websiteGuideSequenceIndex < websiteGuideSequenceTexts.count else { return }

        let index = websiteGuideSequenceIndex
        let text = websiteGuideSequenceTexts[index]
        currentSpokenText = text
        websiteGuideItemStarted?(index)
        AudioSessionManager.shared.configurePlaybackSession()
        synthesizer.speak(websiteGuideUtterance(text: text, agent: agent))
    }

    /// Reads website-builder cards one by one. Advancement is driven exclusively
    /// by AVSpeechSynthesizerDelegate completion, never by guessed timeouts.
    public func speakSequence(
        texts: [String],
        for agent: AgentType,
        onItemStart: @escaping (Int) -> Void,
        completion: @escaping () -> Void
    ) {
        if !AudioSessionManager.shared.isContinuousVoiceSessionActive {
            AppleSpeechRecognizer.shared.stopListening()
        }

        stopForWebsiteGuideReplacement()
        let cleaned = texts.map(cleanTextForSpeech).filter { !$0.isEmpty }
        guard !cleaned.isEmpty else {
            completion()
            return
        }

        websiteGuideSequenceTexts = cleaned
        websiteGuideSequenceAgent = agent
        websiteGuideSequenceIndex = 0
        websiteGuideItemStarted = onItemStart
        websiteGuideCompletion = completion
        isWebsiteGuideSequenceActive = true
        speakNextWebsiteGuideItem()
    }

    /// Énonciation vocale avec le timbre système de l’agent.
    public func speak(text: String, as agent: AgentPersona, rate: Float = AVSpeechUtteranceDefaultSpeechRate) {
        // Hors mode vocal continu, on conserve le comportement mono-source.
        // En mode vocal continu, Whisper reste volontairement en écoute afin que
        // l'utilisateur puisse interrompre Sarah à n'importe quel moment.
        if !AudioSessionManager.shared.isContinuousVoiceSessionActive {
            WhisperSpeechRecognizer.shared.stopListening()
        }
        stop()
        pendingSpeechBlock = nil
        
        let cleaned = cleanTextForSpeech(text)
        guard !cleaned.isEmpty else { return }
        
        AudioSessionManager.shared.configurePlaybackSession()
        
        let utterance = makeUtterance(text: cleaned)
        let resolvedVoice = getSiriVoice(for: agent) ?? AVSpeechSynthesisVoice(language: "fr-FR")
        utterance.voice = resolvedVoice
        
        // Conserver la hauteur d’origine de la voix Apple.
        utterance.rate = rate

        utterance.volume = 1.0
        if agent == .sarah {
            utterance.preUtteranceDelay = 0.02
            utterance.postUtteranceDelay = 0.04
        }

        currentSpokenText = cleaned
        print("🔊 [AgentVoiceManager] Synthèse vocale [\(agent.rawValue)] via \(resolvedVoice?.name ?? "fr-FR") | ID: \(resolvedVoice?.identifier ?? "")")
        synthesizer.speak(utterance)
    }
    
    /// Compatibilité speak(text:for:)
    public func speak(text: String, for agent: AgentType) {
        speak(text: text, as: agent)
    }
    
    /// Passation vocale séquentielle fluide entre deux agents
    public func speakHandoff(transitionText: String, sourceAgent: AgentType, agentGreeting: String, targetAgent: AgentType) {
        if !AudioSessionManager.shared.isContinuousVoiceSessionActive {
            WhisperSpeechRecognizer.shared.stopListening()
        }
        stop()
        
        let cleanTransition = cleanTextForSpeech(transitionText)
        let cleanAgent = cleanTextForSpeech(agentGreeting)
        
        guard !cleanTransition.isEmpty else {
            speak(text: cleanAgent, as: targetAgent)
            return
        }
        
        AudioSessionManager.shared.configurePlaybackSession()
        
        self.pendingSpeechBlock = { [weak self] in
            guard let self = self, !cleanAgent.isEmpty else { return }
            let agentUtterance = self.makeUtterance(text: cleanAgent)
            agentUtterance.voice = self.getSiriVoice(for: targetAgent)
            agentUtterance.rate = AVSpeechUtteranceDefaultSpeechRate
            self.currentSpokenText = cleanAgent
            self.synthesizer.speak(agentUtterance)
        }
        
        let sourceUtterance = makeUtterance(text: cleanTransition)
        sourceUtterance.voice = getSiriVoice(for: sourceAgent)
        sourceUtterance.rate = AVSpeechUtteranceDefaultSpeechRate
        currentSpokenText = cleanTransition
        synthesizer.speak(sourceUtterance)
    }
    
    public func stop() {
        pendingSpeechBlock = nil
        clearWebsiteGuideSequence()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        currentSpokenText = ""

        // Ne jamais conserver la route .playAndRecord une fois la voix coupée.
        if !WhisperSpeechRecognizer.shared.isListening {
            AudioSessionManager.shared.deactivateSession()
        }
    }
    
    public var isSpeaking: Bool {
        return synthesizer.isSpeaking
    }
    
    // MARK: - AVSpeechSynthesizerDelegate
    
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        onSpeechStarted?()
    }
    
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if let next = pendingSpeechBlock {
            pendingSpeechBlock = nil
            next()
            return
        }

        if isWebsiteGuideSequenceActive {
            websiteGuideSequenceIndex += 1
            if websiteGuideSequenceIndex < websiteGuideSequenceTexts.count {
                speakNextWebsiteGuideItem()
                return
            }

            let completion = websiteGuideCompletion
            clearWebsiteGuideSequence()
            currentSpokenText = ""
            completion?()
            AudioSessionManager.shared.deactivateSession()
            onSpeechFinished?()
            return
        }

        currentSpokenText = ""
        AudioSessionManager.shared.deactivateSession()
        onSpeechFinished?()
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        if suppressNextCancelCallback {
            suppressNextCancelCallback = false
            return
        }
        clearWebsiteGuideSequence()
        currentSpokenText = ""
        AudioSessionManager.shared.deactivateSession()
        onSpeechFinished?()
    }
}

/// Alias MultiAgentVoiceManager pour compatibilité globale avec les ViewModels et Services
public typealias MultiAgentVoiceManager = AgentVoiceManager
