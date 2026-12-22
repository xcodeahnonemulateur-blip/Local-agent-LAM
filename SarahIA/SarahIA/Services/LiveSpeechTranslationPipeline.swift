import Foundation
import Darwin
import AVFoundation
import QuartzCore
import Speech
#if canImport(whisper)
import whisper
#endif

/// Pipeline de traduction vocale locale. Une connexion peut être nécessaire au téléchargement initial
/// des langues, mais ni l'audio ni le texte de la conversation ne sont envoyés à un traducteur distant.
///
/// Reconnaissance : Whisper embarqué ou Apple Speech uniquement si la reconnaissance locale est possible.
///
/// Déroulé :
/// 1. Pendant que la personne parle : aperçu du texte reconnu et de la traduction.
/// 2. Après une pause : transcription finale, traduction par le moteur local, puis lecture si activée.
/// 3. Pendant que Sarah parle, le micro est ignoré : le téléphone ne retraduit jamais sa propre voix.
///    L'écoute reprend toute seule dès que la voix a fini.
public final class LiveSpeechTranslationPipeline: NSObject, SFSpeechRecognizerDelegate, AVSpeechSynthesizerDelegate {

    public static let shared = LiveSpeechTranslationPipeline()

    // Callbacks pour l'interface (toujours appelés sur le thread principal)
    public var onTranscriptItemUpdated: ((LiveTranscriptItem) -> Void)?
    public var onAudioEnergyLevel: ((Float) -> Void)?
    var onRecognitionNotice: ((String?) -> Void)?

    /// Moteur de reconnaissance actuellement utilisé (affichable dans l'interface).
    public enum RecognitionMode: String {
        case apple = "Apple"
        case whisper = "Whisper (hors ligne)"
        case unavailable = "Indisponible"
    }

    public private(set) var currentRecognitionMode: RecognitionMode = .unavailable

    // Read on the main queue by the Watch start handshake, not on the audio thread.
    var isRecognitionReady: Bool { isPipelineRunning && currentRecognitionMode != .unavailable }

    // MARK: - Réglages de réactivité

    /// Silence après lequel la phrase est considérée comme terminée.
    private let endOfSentenceSilence: TimeInterval = 0.8
    /// Intervalle minimal entre deux traductions rapides des sous-titres.
    private let partialTranslationInterval: TimeInterval = 0.9
    /// Délai avant de réécouter après la fin de la voix (évite d'attraper la fin du son).
    private let resumeListeningDelay: TimeInterval = 0.25
    /// Fréquence max de mise à jour de l'animation du micro (~15 images/s).
    private let energyUpdateInterval: CFTimeInterval = 1.0 / 15.0

    // Whisper
    private let whisperSampleRate: Double = 16_000
    private let whisperVoiceThresholdDB: Float = -45
    private let whisperMinimumVoicedFrames = 1_600 // 100 ms of speech, excluding pre-roll and silence
    private let whisperEndSilenceFrames = 16_000 // 1 second on the audio timeline
    private let whisperPartialInterval: TimeInterval = 2.5
    private let whisperMinimumSpeech: Double = 0.5
    private let whisperMaximumSegment: Double = 25
    private let whisperPreRoll: Double = 0.4

    // MARK: - Reconnaissance Apple

    private var localSpeechRecognizer: SFSpeechRecognizer?
    private var localRecognitionTask: SFSpeechRecognitionTask?

    // MARK: - État partagé avec le thread audio (protégé par `audioLock`)

    private let audioLock = NSLock()
    private var _mode: RecognitionMode = .unavailable
    private var _activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var _isMicSuspended = false
    private var _whisperSamples: [Float] = []
    private var _whisperHasSpeech = false
    private var _whisperLastVoiceFrame = 0
    private var _whisperVoicedFrames = 0
    private var _whisperStreamID = UUID()
    private var _whisperFinalizeRequested = false
    private var _converter: AVAudioConverter?
    private var _converterInputFormat: AVAudioFormat?
    private var lastEnergyUpdate: CFTimeInterval = 0

    // MARK: - Synthèse vocale

    private let speechSynthesizer = AVSpeechSynthesizer()
    private var speakingUtterance: AVSpeechUtterance?
    private var playbackPausedMicrophone = false

    // MARK: - État (thread principal uniquement)

    private var currentLanguagePair = LiveLanguagePair()
    private var isPipelineRunning = false
    private var pipelineEpoch = 0 // Invalidation des réponses d'une ancienne session
    /// Incrémenté à chaque nouvelle session : les résultats d'une ancienne session sont ignorés.
    private var recognitionGeneration = 0
    private var appleEmptyTerminations = 0
    private var preferWhisperUntil: TimeInterval = 0

    private var currentSegmentId = UUID().uuidString
    private var currentOriginalText = ""
    private struct PartialTranslation {
        let sourceText: String
        let translatedText: String
        let attribution: String?

        func matches(_ text: String) -> Bool {
            sourceText.trimmingCharacters(in: .whitespacesAndNewlines) ==
                text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private var currentPartialTranslation: PartialTranslation?
    private var silenceTimer: Timer?

    private var isPartialTranslationInFlight = false
    private var pendingPartialText: String?
    private var lastPartialTranslationDate = Date.distantPast

    private var whisperPartialTimer: Timer?
    private var whisperPartialRequestID: UUID?
    private var hasShownUnavailableNotice = false
    private struct WaitingPhrase {
        let text: String
        let segmentId: String
        let pair: LiveLanguagePair
    }
    private var waitingForLanguagePack: [WaitingPhrase] = []
    private var packObserver: NSObjectProtocol?


    private override init() {
        super.init()
        speechSynthesizer.delegate = self
        packObserver = NotificationCenter.default.addObserver(
            forName: TranslationEngine.offlinePairFinished, object: nil, queue: .main
        ) { [weak self] notification in
            guard let key = notification.userInfo?["pair"] as? String else { return }
            self?.retryWaitingPhrases(for: key)
        }
    }

    // MARK: - Démarrage / Arrêt

    private var allowsAppleSpeechPrompt = true

    public func startPipeline(with languagePair: LiveLanguagePair, allowAppleSpeechPrompt: Bool = true) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            self.stopPipelineOnMain()
            self.currentLanguagePair = languagePair
            self.allowsAppleSpeechPrompt = allowAppleSpeechPrompt
            self.isPipelineRunning = true
            self.hasShownUnavailableNotice = false
            self.appleEmptyTerminations = 0
            self.preferWhisperUntil = 0
            let recognitionEpoch = self.pipelineEpoch

            // Packs de traduction Google + modèle Whisper : prêts pour le hors ligne
            TranslationEngine.shared.prepareOfflinePacks(for: [languagePair.sourceLanguage, languagePair.targetLanguage])
            LiveWhisperTranscriber.shared.prepare()

            let localeId = self.localeIdentifier(for: languagePair.sourceLanguage)
            if languagePair.sourceLanguage == "en",
               !SFSpeechRecognizer.supportedLocales().contains(where: {
                   LiveEnglishAccent.canonical($0.identifier) == localeId
               }) {
                // Whisper still receives the language 'en', not a regional locale.
                self.localSpeechRecognizer = nil
            } else {
                self.localSpeechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
            }
            self.localSpeechRecognizer?.delegate = self

            // The on-device model can listen immediately, including while Apple’s
            // optional Speech permission is not determined. No cloud speech is required.
            self.startRecognitionSession()
            // A Watch command may arrive before the phone user can answer a system dialog.
            // Whisper and already-authorized on-device Speech still work without this prompt.
            guard !self.isRecognitionReady, allowAppleSpeechPrompt else { return }
            self.requestSpeechAuthorizationIfNeeded { [weak self] authorized in
                guard let self = self,
                      self.isPipelineRunning,
                      self.pipelineEpoch == recognitionEpoch,
                      !self.isRecognitionReady else { return }
                if !authorized {
                    print("⚠️ [Traduction] Reconnaissance Apple non autorisée : Whisper uniquement")
                }
                self.startRecognitionSession()
            }
        }
    }

    public func updateLanguagePair(_ newPair: LiveLanguagePair) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            let needsRestart = newPair.sourceLanguage != self.currentLanguagePair.sourceLanguage
                || newPair.targetLanguage != self.currentLanguagePair.targetLanguage
            self.currentLanguagePair = newPair
            if needsRestart && self.isPipelineRunning {
                self.startPipeline(with: newPair, allowAppleSpeechPrompt: self.allowsAppleSpeechPrompt)
            } else if !newPair.isVoiceEnabled, self.speechSynthesizer.isSpeaking {
                // Le bouton Muet coupe immédiatement la lecture puis reprend le micro.
                self.speakingUtterance = nil
                self.speechSynthesizer.stopSpeaking(at: .immediate)
                self.resumeListening()
            }
        }
    }

    public func stopPipeline() {
        runOnMain { [weak self] in
            self?.stopPipelineOnMain()
        }
    }

    private func stopPipelineOnMain() {
        pipelineEpoch += 1
        let wasRunning = isPipelineRunning
        isPipelineRunning = false
        currentRecognitionMode = .unavailable
        silenceTimer?.invalidate()
        silenceTimer = nil
        pendingPartialText = nil
        waitingForLanguagePack.removeAll()
        onRecognitionNotice?(nil)
        isPartialTranslationInFlight = false
        lastPartialTranslationDate = .distantPast

        endRecognitionSession()
        setMicSuspended(false)

        speakingUtterance = nil
        playbackPausedMicrophone = false
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        if wasRunning {
            LiveWhisperTranscriber.shared.release()
        }
    }

    // MARK: - Ingestion des buffers micro (thread audio)

    @discardableResult
    public func processMicrophoneBuffer(_ buffer: AVAudioPCMBuffer) -> Bool {
        audioLock.lock()
        let mode = _mode
        let request = _activeRequest
        let suspended = _isMicSuspended
        audioLock.unlock()

        // Pendant que Sarah parle, on n'écoute pas : pas d'écho, pas de boucle.
        // A synthesis pause deliberately consumes a live packet; the Watch must not replay it.
        guard !suspended else { return true }

        switch mode {
        case .apple:
            guard let request else { return false }
            request.append(buffer)
        case .whisper:
            appendToWhisper(buffer)
        case .unavailable:
            return false
        }
        publishAudioEnergy(buffer: buffer)
        return true
    }

    private func publishAudioEnergy(buffer: AVAudioPCMBuffer) {
        let now = CACurrentMediaTime()
        guard now - lastEnergyUpdate >= energyUpdateInterval else { return }
        lastEnergyUpdate = now

        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var sum: Float = 0.0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrtf(sum / Float(frameLength))
        let normalized = min(max(rms * 10.0, 0.0), 1.0)

        DispatchQueue.main.async { [weak self] in
            self?.onAudioEnergyLevel?(normalized)
        }
    }

    private func setMicSuspended(_ suspended: Bool) {
        audioLock.lock()
        _isMicSuspended = suspended
        audioLock.unlock()
        if suspended {
            onAudioEnergyLevel?(0)
        }
    }

    // MARK: - Choix du moteur de reconnaissance

    private func chooseRecognitionMode() -> RecognitionMode {
        if LiveWhisperTranscriber.isAvailable && LiveWhisperTranscriber.hasEligibleEnhancedModel { return .whisper }
        if LiveWhisperTranscriber.isAvailable &&
           (currentLanguagePair.sourceLanguage == "he" ||
            ProcessInfo.processInfo.systemUptime < preferWhisperUntil) { return .whisper }
        let appleAuthorized = SFSpeechRecognizer.authorizationStatus() == .authorized
        let appleWorks: Bool = {
            guard appleAuthorized, let recognizer = localSpeechRecognizer, recognizer.isAvailable else { return false }
            return recognizer.supportsOnDeviceRecognition
        }()
        if appleWorks { return .apple }
        if LiveWhisperTranscriber.isAvailable { return .whisper }
        return .unavailable
    }

    // MARK: - Session de reconnaissance

    private func startRecognitionSession() {
        guard isPipelineRunning else { return }

        endRecognitionSession()

        recognitionGeneration += 1
        currentSegmentId = UUID().uuidString
        currentOriginalText = ""
        currentPartialTranslation = nil
        pendingPartialText = nil

        let mode = chooseRecognitionMode()
        currentRecognitionMode = mode

        switch mode {
        case .apple:
            onRecognitionNotice?(nil)
            startAppleSession()
        case .whisper:
            onRecognitionNotice?(nil)
            startWhisperSession()
        case .unavailable:
            showUnavailableNoticeOnce()
            let epoch = pipelineEpoch
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self, self.isPipelineRunning, self.pipelineEpoch == epoch,
                      !self.isRecognitionReady else { return }
                self.startRecognitionSession()
            }
        }
    }

    private func endRecognitionSession() {
        recognitionGeneration += 1
        whisperPartialRequestID = nil

        audioLock.lock()
        let request = _activeRequest
        _activeRequest = nil
        _mode = .unavailable
        _whisperSamples.removeAll(keepingCapacity: true)
        _whisperHasSpeech = false
        _whisperLastVoiceFrame = 0
        _whisperVoicedFrames = 0
        _whisperStreamID = UUID()
        _whisperFinalizeRequested = false
        audioLock.unlock()

        request?.endAudio()
        localRecognitionTask?.cancel()
        localRecognitionTask = nil

        whisperPartialTimer?.invalidate()
        whisperPartialTimer = nil
    }

    private func showUnavailableNoticeOnce() {
        guard !hasShownUnavailableNotice else { return }
        hasShownUnavailableNotice = true
        let message = "Reconnaissance vocale indisponible pour cette langue."
        onRecognitionNotice?(message)
        publishItem(
            id: "sarah-notice-\(UUID().uuidString)",
            isSpeech: false,
            original: message,
            originalLanguage: "fr",
            translated: "Mode hors ligne",
            targetLanguage: "fr",
            isFinal: true
        )
    }

    // MARK: - Mode Apple

    private func startAppleSession() {
        guard let recognizer = localSpeechRecognizer, recognizer.supportsOnDeviceRecognition else {
            if LiveWhisperTranscriber.isAvailable {
                currentRecognitionMode = .whisper
                startWhisperSession()
            } else {
                currentRecognitionMode = .unavailable
                showUnavailableNoticeOnce()
            }
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }
        // Sur l'iPhone quand c'est possible (plus rapide, marche sans Internet)
        // Never allow Apple Speech to forward the recording, even if its availability changes.
        request.requiresOnDeviceRecognition = true

        let generation = recognitionGeneration

        audioLock.lock()
        _activeRequest = request
        _mode = .apple
        audioLock.unlock()

        localRecognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                self?.handleAppleRecognition(result: result, error: error, generation: generation)
            }
        }
    }

    private func handleAppleRecognition(result: SFSpeechRecognitionResult?, error: Error?, generation: Int) {
        // Résultat d'une ancienne session : ignoré (c'est ce qui causait les répétitions)
        guard generation == recognitionGeneration, isPipelineRunning else { return }

        if let result = result {
            let transcription = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
            if !transcription.isEmpty && transcription != currentOriginalText {
                appleEmptyTerminations = 0
                currentOriginalText = transcription
                showPartial(transcription)

                // Détection de fin de phrase par le silence
                silenceTimer?.invalidate()
                silenceTimer = Timer.scheduledTimer(withTimeInterval: endOfSentenceSilence, repeats: false) { [weak self] _ in
                    self?.finalizeAppleSegment()
                }
            }
            if result.isFinal {
                if currentOriginalText.isEmpty { recoverEmptyAppleSession(generation: generation) }
                else { finalizeAppleSegment() }
                return
            }
        }

        if error != nil {
            // Fin de session côté iOS (limite de durée, interruption ou silence prolongé).
            // Le moteur local est sélectionné de nouveau pour la prochaine phrase.
            if !currentOriginalText.isEmpty {
                finalizeAppleSegment()
            } else {
                recoverEmptyAppleSession(generation: generation)
            }
        }
    }

    private func recoverEmptyAppleSession(generation: Int) {
        guard generation == recognitionGeneration else { return }
        appleEmptyTerminations += 1
        endRecognitionSession()
        if appleEmptyTerminations >= 2 && LiveWhisperTranscriber.isAvailable {
            preferWhisperUntil = ProcessInfo.processInfo.systemUptime + 30
            startRecognitionSession()
            return
        }
        let epoch = pipelineEpoch
        let expectedGeneration = recognitionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.isPipelineRunning, self.pipelineEpoch == epoch,
                  self.recognitionGeneration == expectedGeneration else { return }
            self.startRecognitionSession()
        }
    }

    private func finalizeAppleSegment() {
        silenceTimer?.invalidate()
        silenceTimer = nil

        let text = currentOriginalText
        guard !text.isEmpty else { return }

        let segmentId = currentSegmentId
        let partial = currentPartialTranslation
        let pair = currentLanguagePair
        let willSpeak = pair.isVoiceEnabled

        // On coupe la session : la phrase suivante repartira de zéro (plus de texte accumulé)
        endRecognitionSession()
        currentOriginalText = ""
        currentPartialTranslation = nil
        pendingPartialText = nil

        // Continue listening while the previous sentence is being translated.
        startRecognitionSession()

        translateAndSpeak(text: text, segmentId: segmentId, pair: pair, partial: partial, willSpeak: willSpeak)
    }

    // MARK: - Mode Whisper (hors ligne)

    private func startWhisperSession() {
        audioLock.lock()
        _mode = .whisper
        _whisperSamples.removeAll(keepingCapacity: true)
        _whisperHasSpeech = false
        _whisperLastVoiceFrame = 0
        _whisperVoicedFrames = 0
        _whisperStreamID = UUID()
        _whisperFinalizeRequested = false
        audioLock.unlock()

        whisperPartialTimer = Timer.scheduledTimer(withTimeInterval: whisperPartialInterval, repeats: true) { [weak self] _ in
            self?.runWhisperPartial()
        }
    }

    /// Thread audio : conversion 16 kHz mono, détection de voix et de fin de phrase.
    private func appendToWhisper(_ buffer: AVAudioPCMBuffer) {
        guard let chunk = convertTo16kMono(buffer), !chunk.isEmpty else { return }

        let rms = sqrtf(chunk.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.count))
        let db = 20 * log10f(max(rms, 0.000_001))
        var streamToFinalize: UUID?

        audioLock.lock()
        if _mode == .whisper && !_whisperFinalizeRequested {
            _whisperSamples.append(contentsOf: chunk)

            if db >= whisperVoiceThresholdDB {
                _whisperHasSpeech = true
                _whisperLastVoiceFrame = _whisperSamples.count
                _whisperVoicedFrames += chunk.count
            }

            let quietFrames = _whisperSamples.count - _whisperLastVoiceFrame
            if _whisperHasSpeech && _whisperVoicedFrames < whisperMinimumVoicedFrames
                && quietFrames >= whisperEndSilenceFrames {
                // A short impulse isn't a sentence. Keep only the pre-roll for the next speaker.
                _whisperHasSpeech = false
                _whisperVoicedFrames = 0
                _whisperLastVoiceFrame = 0
            }
            if !_whisperHasSpeech {
                let keep = Int(whisperPreRoll * whisperSampleRate)
                if _whisperSamples.count > keep {
                    _whisperSamples.removeFirst(_whisperSamples.count - keep)
                }
            } else if quietFrames >= whisperEndSilenceFrames
                        || _whisperSamples.count >= Int(whisperMaximumSegment * whisperSampleRate) {
                _whisperFinalizeRequested = true
                streamToFinalize = _whisperStreamID
            }
        }
        audioLock.unlock()

        if let streamToFinalize {
            DispatchQueue.main.async { [weak self] in
                self?.finalizeWhisperSegment(streamID: streamToFinalize)
            }
        }
    }

    private func convertTo16kMono(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: whisperSampleRate,
            channels: 1,
            interleaved: false
        ) else { return nil }

        audioLock.lock()
        if _converter == nil || _converterInputFormat != buffer.format {
            _converter = AVAudioConverter(from: buffer.format, to: targetFormat)
            _converterInputFormat = buffer.format
        }
        let converter = _converter
        audioLock.unlock()

        guard let converter = converter else { return nil }

        let ratio = whisperSampleRate / max(1, buffer.format.sampleRate)
        let capacity = AVAudioFrameCount(max(1, Int(Double(buffer.frameLength) * ratio) + 32))
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }

        var supplied = false
        var conversionError: NSError?
        let status = converter.convert(to: converted, error: &conversionError) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard conversionError == nil, status != .error,
              let channel = converted.floatChannelData?[0], converted.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
    }

    /// Sous-titres partiels Whisper (environ une fois par seconde pendant que la personne parle).
    private func runWhisperPartial() {
        guard isPipelineRunning, whisperPartialRequestID == nil else { return }
        // L'inférence partielle sur tout le buffer en permanence surcharge l'iPhone.
        // En économie d'énergie / chauffe, on garde seulement la transcription finale.
        let state = ProcessInfo.processInfo.thermalState
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled,
              state != .serious, state != .critical else { return }

        audioLock.lock()
        let isWhisper = _mode == .whisper
        let hasSpeech = _whisperHasSpeech
        let finalizing = _whisperFinalizeRequested
        let voicedFrames = _whisperVoicedFrames
        let snapshot = _whisperSamples
        audioLock.unlock()

        guard isWhisper, hasSpeech, !finalizing, voicedFrames >= whisperMinimumVoicedFrames,
              Double(snapshot.count) / whisperSampleRate >= whisperMinimumSpeech else { return }

        let requestID = UUID()
        whisperPartialRequestID = requestID
        let generation = recognitionGeneration
        let segmentId = currentSegmentId
        let language = currentLanguagePair.sourceLanguage

        Task { [weak self] in
            let text = await LiveWhisperTranscriber.shared.transcribe(snapshot, language: language, skipIfBusy: true)
            await MainActor.run {
                guard let self, self.whisperPartialRequestID == requestID else { return }
                self.whisperPartialRequestID = nil
                guard let text = text,
                      generation == self.recognitionGeneration,
                      segmentId == self.currentSegmentId,
                      text != self.currentOriginalText else { return }
                self.currentOriginalText = text
                self.showPartial(text)
            }
        }
    }

    private func finalizeWhisperSegment(streamID: UUID) {
        guard isPipelineRunning else { return }

        audioLock.lock()
        guard _mode == .whisper, _whisperStreamID == streamID, _whisperFinalizeRequested else {
            audioLock.unlock()
            return
        }
        let samples = _whisperSamples
        _whisperSamples.removeAll(keepingCapacity: true)
        _whisperHasSpeech = false
        _whisperLastVoiceFrame = 0
        _whisperVoicedFrames = 0
        _whisperStreamID = UUID()
        _whisperFinalizeRequested = false
        audioLock.unlock()

        let epoch = pipelineEpoch
        let segmentId = currentSegmentId
        let partialText = currentOriginalText
        let partial = currentPartialTranslation
        let pair = currentLanguagePair
        let willSpeak = pair.isVoiceEnabled

        // Nouveau segment pour la phrase suivante (l'écoute continue si Sarah ne parle pas)
        currentSegmentId = UUID().uuidString
        currentOriginalText = ""
        currentPartialTranslation = nil
        pendingPartialText = nil

        Task { [weak self] in
            let finalText = await LiveWhisperTranscriber.shared.transcribe(samples, language: pair.sourceLanguage)
            await MainActor.run {
                guard let self = self, self.isPipelineRunning,
                      self.pipelineEpoch == epoch else { return }
                guard let text = finalText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                    if !partialText.isEmpty {
                        // An interim guess must never become a spoken final translation.
                        self.publishItem(id: segmentId, isSpeech: true, original: partialText,
                                         originalLanguage: pair.sourceLanguage,
                                         translated: "Traduction indisponible · phrase mal entendue. Réessaie.",
                                         targetLanguage: pair.targetLanguage, isFinal: true)
                    }
                    return
                }
                self.translateAndSpeak(text: text, segmentId: segmentId, pair: pair, partial: partial, willSpeak: willSpeak)
            }
        }
    }

    // MARK: - Sous-titres en direct (communs aux deux moteurs)

    private func showPartial(_ text: String) {
        // A translation for an earlier prefix must not be shown with a newer source.
        let matchingPartial = currentPartialTranslation.flatMap { $0.matches(text) ? $0 : nil }
        publishLocalItem(original: text, partial: matchingPartial)

        // Schedule the current text under the existing rate limit.
        pendingPartialText = text
        schedulePartialTranslation()
    }

    private func schedulePartialTranslation() {
        guard !isPartialTranslationInFlight, let text = pendingPartialText else { return }

        let wait = partialTranslationInterval - Date().timeIntervalSince(lastPartialTranslationDate)
        if wait > 0 {
            isPartialTranslationInFlight = true
            let epoch = pipelineEpoch
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, self.isPipelineRunning, self.pipelineEpoch == epoch else { return }
                self.isPartialTranslationInFlight = false
                self.schedulePartialTranslation()
            }
            return
        }

        pendingPartialText = nil
        isPartialTranslationInFlight = true
        lastPartialTranslationDate = Date()

        let segmentId = currentSegmentId
        let pair = currentLanguagePair
        let epoch = pipelineEpoch

        Task { [weak self] in
            let result = await TranslationEngine.shared.translateDetailed(
                text: text,
                sourceLang: pair.sourceLanguage,
                targetLang: Self.targetEnum(pair.targetLanguage),
                quality: .fast
            )
            await MainActor.run {
                guard let self = self, self.isPipelineRunning,
                      self.pipelineEpoch == epoch else { return }
                self.isPartialTranslationInFlight = false
                if let result, segmentId == self.currentSegmentId {
                    let partial = PartialTranslation(sourceText: text, translatedText: result.text,
                                                     attribution: result.engine.attribution)
                    if partial.matches(self.currentOriginalText) {
                        self.currentPartialTranslation = partial
                        self.publishLocalItem(original: self.currentOriginalText, partial: partial)
                    }
                }
                self.schedulePartialTranslation()
            }
        }
    }

    // MARK: - Phrase terminée : traduction finale + voix

    private func translateAndSpeak(text: String, segmentId: String, pair: LiveLanguagePair, partial: PartialTranslation?, willSpeak: Bool) {
        let matchingPartial = partial.flatMap { $0.matches(text) ? $0 : nil }
        publishItem(id: segmentId, isSpeech: true, original: text,
                    originalLanguage: pair.sourceLanguage, translated: matchingPartial?.translatedText ?? "…",
                    targetLanguage: pair.targetLanguage, isFinal: false, attribution: matchingPartial?.attribution)
        completePhrase(WaitingPhrase(text: text, segmentId: segmentId, pair: pair),
                       matchingPartial: matchingPartial, willSpeak: willSpeak, mayWaitForPack: true)
    }

    private func completePhrase(_ phrase: WaitingPhrase, matchingPartial: PartialTranslation? = nil,
                                willSpeak: Bool, mayWaitForPack: Bool) {
        let epoch = pipelineEpoch
        let pair = phrase.pair
        Task { [weak self] in
            let result = await TranslationEngine.shared.translateDetailed(
                text: phrase.text, sourceLang: pair.sourceLanguage,
                targetLang: Self.targetEnum(pair.targetLanguage), quality: .best,
                allowModelDownload: mayWaitForPack
            )
            await MainActor.run {
                guard let self, self.isPipelineRunning, epoch == self.pipelineEpoch else { return }
                let actual = result.flatMap { $0.engine == .none ? nil : $0 }
                if actual == nil && matchingPartial == nil && mayWaitForPack {
                    switch TranslationEngine.shared.livePackState(from: pair.sourceLanguage, to: pair.targetLanguage) {
                    case .downloading:
                        if self.waitingForLanguagePack.count >= 16 {
                            let old = self.waitingForLanguagePack.removeFirst()
                            self.finishWithoutTranslation(old)
                        }
                        self.waitingForLanguagePack.append(phrase)
                        self.publishItem(id: phrase.segmentId, isSpeech: true, original: phrase.text,
                                         originalLanguage: pair.sourceLanguage,
                                         translated: "Téléchargement des langues…",
                                         targetLanguage: pair.targetLanguage, isFinal: false)
                        return
                    case .ready:
                        // Download completion can race the first result.
                        self.completePhrase(phrase, willSpeak: willSpeak, mayWaitForPack: false)
                        return
                    case .unavailable: break
                    }
                }
                guard let translated = actual?.text ?? matchingPartial?.translatedText else {
                    self.finishWithoutTranslation(phrase)
                    return
                }
                self.publishItem(id: phrase.segmentId, isSpeech: true, original: phrase.text,
                                 originalLanguage: pair.sourceLanguage, translated: translated,
                                 targetLanguage: pair.targetLanguage, isFinal: true,
                                 attribution: actual?.engine.attribution ?? matchingPartial?.attribution)
                if willSpeak { self.speak(translated, language: pair.targetLanguage) }
            }
        }
    }

    private func retryWaitingPhrases(for key: String) {
        guard isPipelineRunning else { return }
        let matches: (WaitingPhrase) -> Bool = { "\($0.pair.sourceLanguage)|\($0.pair.targetLanguage)" == key }
        let ready = waitingForLanguagePack.filter(matches)
        waitingForLanguagePack.removeAll(where: matches)
        for phrase in ready {
            // Recover subtitles only; don't read old phrases over the current speaker.
            completePhrase(phrase, willSpeak: false, mayWaitForPack: false)
        }
    }

    private func finishWithoutTranslation(_ phrase: WaitingPhrase) {
        // Keep the source visible; an error or token subset isn't a translation.
        publishItem(id: phrase.segmentId, isSpeech: true, original: phrase.text,
                    originalLanguage: phrase.pair.sourceLanguage,
                    translated: "Traduction indisponible · vérifie les langues hors ligne.",
                    targetLanguage: phrase.pair.targetLanguage, isFinal: true)
    }

    // MARK: - Synthèse vocale

    private func speak(_ text: String, language: String) {
        let live = LiveTranslationSession.shared
        let headphones = LiveTranslationSession.headphonesConnected
        let continuousWatch = live.microphoneSource == .watch && live.prioritizesContinuousWatchListening
        // Prevent the open Watch mic from hearing the phone's spoken translation.
        // On this path the subtitles remain live; readback is offered in headphones.
        guard currentLanguagePair.isVoiceEnabled,
              (!(live.headphonesOnly || continuousWatch) || headphones),
              !text.isEmpty, text != "…", let voice = bestVoice(for: language) else { return }

        if continuousWatch && speechSynthesizer.isSpeaking { return }
        if playbackPausedMicrophone || !continuousWatch {
            setMicSuspended(!continuousWatch)
        }
        playbackPausedMicrophone = !continuousWatch

        let utterance = MultiAgentVoiceManager.shared.makeUtterance(text: text)
        utterance.voice = voice
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0

        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        // Sortie audible : si iOS a placé le son sur l'écouteur du haut, on repasse sur le haut-parleur.
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        if outputs.count == 1, outputs.first?.portType == .builtInReceiver {
            try? session.overrideOutputAudioPort(.speaker)
        }
        speakingUtterance = utterance
        speechSynthesizer.speak(utterance)

        // Secours si iOS ne renvoie aucun delegate de fin de lecture.
        let epoch = pipelineEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            guard let self = self, self.isPipelineRunning, self.pipelineEpoch == epoch,
                  self.speakingUtterance === utterance,
                  !self.speechSynthesizer.isSpeaking else { return }
            self.speakingUtterance = nil
            self.resumeListening()
        }
    }

    private func resumeListening() {
        // With the Watch and headphones there was no pause: never reset that live session.
        guard playbackPausedMicrophone else { return }
        let epoch = pipelineEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + resumeListeningDelay) { [weak self] in
            guard let self = self, self.isPipelineRunning, self.pipelineEpoch == epoch,
                  !self.speechSynthesizer.isSpeaking else { return }
            guard self.playbackPausedMicrophone else { return }
            self.playbackPausedMicrophone = false
            self.setMicSuspended(false)
            self.startRecognitionSession()
        }
    }

    /// Voix de meilleure qualité installée pour la langue (Premium > Améliorée > Standard).
    private static func voicePreferenceKey(_ code: String) -> String {
        "sarah.translateLive.voice." + (code == "en" ? LiveEnglishAccent.saved : code)
    }

    /// The public iOS catalog only. This does not read or select Siri’s private voice.
    static func systemVoices(for code: String) -> [AVSpeechSynthesisVoice] {
        let variants = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.split(separator: "-").first?.lowercased() == code.lowercased() }
            .sorted {
                if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
                if $0.language != $1.language { return $0.language < $1.language }
                if $0.name != $1.name { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return $0.identifier < $1.identifier
            }
        guard code == "en" else { return variants }
        let selected = variants.filter { LiveEnglishAccent.canonical($0.language) == LiveEnglishAccent.saved }
        return selected.isEmpty ? variants : selected
    }

    static func selectedVoiceID(for code: String) -> String {
        guard let id = UserDefaults.standard.string(forKey: voicePreferenceKey(code)),
              systemVoices(for: code).contains(where: { $0.identifier == id }) else { return "" }
        return id
    }

    static func saveVoice(id: String, for code: String) {
        let key = voicePreferenceKey(code)
        if id.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if systemVoices(for: code).contains(where: { $0.identifier == id }) {
            UserDefaults.standard.set(id, forKey: key)
        }
    }

    private func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let localeCode = localeIdentifier(for: language)
        let voices = Self.systemVoices(for: language)
        if let id = UserDefaults.standard.string(forKey: Self.voicePreferenceKey(language)),
           let selected = voices.first(where: { $0.identifier == id }) {
            return selected
        }
        // Prefer the best quality before region: e.g. a better fr-CA voice over a basic fr-FR voice.
        if let first = voices.first {
            return voices.first(where: { $0.quality == first.quality && $0.language == localeCode }) ?? first
        }
        return AVSpeechSynthesisVoice(language: localeCode)
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard speakingUtterance === utterance else { return }
        speakingUtterance = nil
        resumeListening()
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard speakingUtterance === utterance else { return }
        speakingUtterance = nil
        resumeListening()
    }

    // MARK: - Publication vers l'UI

    private func publishLocalItem(original: String, partial: PartialTranslation?) {
        publishItem(
            id: currentSegmentId,
            isSpeech: true,
            original: original,
            originalLanguage: currentLanguagePair.sourceLanguage,
            translated: partial?.translatedText ?? "…",
            targetLanguage: currentLanguagePair.targetLanguage,
            isFinal: false,
            attribution: partial?.attribution
        )
    }

    private func publishItem(id: String, isSpeech: Bool, original: String, originalLanguage: String, translated: String, targetLanguage: String, isFinal: Bool, attribution: String? = nil) {
        let item = LiveTranscriptItem(
            id: id,
            isSpeech: isSpeech,
            originalText: original,
            originalLanguage: originalLanguage,
            translatedText: translated,
            targetLanguage: targetLanguage,
            isFinal: isFinal,
            attribution: attribution
        )
        onTranscriptItemUpdated?(item)
    }

    // MARK: - Autorisations

    private func requestSpeechAuthorizationIfNeeded(_ completion: @escaping (Bool) -> Void) {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            completion(true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async { completion(status == .authorized) }
            }
        default:
            completion(false)
        }
    }

    // MARK: - Helpers

    private func runOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private static func targetEnum(_ code: String) -> TranslationEngine.TargetLanguage {
        switch code {
        case "en": return .english
        case "he": return .hebrew
        default: return .french
        }
    }

    private func localeIdentifier(for langCode: String) -> String {
        switch langCode {
        case "en": return LiveEnglishAccent.saved
        case "he": return "he-IL"
        case "fr": return "fr-FR"
        default: return "fr-FR"
        }
    }
}

// MARK: - Whisper hors ligne pour la traduction en direct

/// Transcription hors ligne pour la traduction en direct, avec le même moteur et le même modèle
/// que le mode vocal (whisper.cpp et modèle de base du pack installé).
/// Contexte séparé : le mode vocal du chat n'est jamais touché. Libéré à la fermeture de l'écran.
final class LiveWhisperTranscriber {
    static let shared = LiveWhisperTranscriber()

    private let queue = DispatchQueue(label: "sarah.live.whisper", qos: .userInitiated)
    private let lock = NSLock()
    private var pendingInferences = 0
    private var context: OpaquePointer?
    /// Le modèle chargé utilise-t-il la puce graphique (GPU) ?
    private var contextUsesGPU = false
    /// Vrai si le GPU a refusé de charger le modèle : inutile de réessayer.
    private var gpuUnavailable = false
    private var contextTier: WeightTier = .base
    private var failedEnhancedTiers: Set<WeightTier> = []

    // iOS refuse le GPU quand l'écran est éteint : on recharge alors Whisper sur le processeur,
    // puis de nouveau sur le GPU quand l'app revient au premier plan.
    private static let backgroundLock = NSLock()
    private static var appInBackground = false

    static func setAppInBackground(_ value: Bool) {
        backgroundLock.lock()
        appInBackground = value
        backgroundLock.unlock()
    }

    private static var isAppInBackground: Bool {
        backgroundLock.lock()
        defer { backgroundLock.unlock() }
        return appInBackground
    }

    private enum WeightTier: String {
        case base = "ggml-base"
        case small = "ggml-small-q5_1"
        case turbo = "ggml-large-v3-turbo-q5_0"

        var installedURL: URL? {
            switch self {
            case .base: return SarahEnginePackInstaller.speechURL
            case .small: return SarahEnginePackInstaller.smallSpeechURL
            case .turbo: return SarahEnginePackInstaller.turboSpeechURL
            }
        }
    }

    static func enhancement(for identifier: String) -> SarahEnginePackInstaller.Asset? {
        switch deviceTier(for: identifier) {
        case .base: return nil
        case .small: return SarahEnginePackInstaller.standardSpeech
        case .turbo: return SarahEnginePackInstaller.turboSpeech
        }
    }

    private static let hardwareModel: String = {
        var length = 0
        guard sysctlbyname("hw.machine", nil, &length, nil, 0) == 0, (2...256).contains(length) else { return "" }
        var name = [CChar](repeating: 0, count: length)
        guard sysctlbyname("hw.machine", &name, &length, nil, 0) == 0 else { return "" }
        return String(cString: name)
    }()

    // Identifier families are not marketing numbers (iPhone15,4 is an iPhone 15).
    private static func deviceTier(for identifier: String) -> WeightTier {
        if identifier == "iPhone10,3" || identifier == "iPhone10,6" { return .small }  // iPhone X
        let parts = identifier.split(separator: ",")
        guard parts.count == 2, parts[0].hasPrefix("iPhone"),
              let family = Int(parts[0].dropFirst("iPhone".count)),
              let variant = Int(parts[1]), variant > 0 else { return .base }
        switch family {
        case 11...15: return .small  // XS/XR through 15/15 Plus; includes 14 Pro
        case 16: return (variant == 1 || variant == 2) ? .turbo : .small  // 15 Pro / Pro Max
        case 17...19: return .turbo  // iPhone 16 through 18 Pro Max
        default: return .base
        }
    }

    private static var eligibleEnhancedTiers: [WeightTier] {
        #if canImport(whisper) && !targetEnvironment(simulator)
        guard #available(iOS 16.2, *), !isAppInBackground else { return [] }
        let info = ProcessInfo.processInfo
        guard !info.isLowPowerModeEnabled,
              info.thermalState == .nominal || info.thermalState == .fair else { return [] }
        // Headroom under the process memory limit, not the advertised device RAM.
        // Floors are conservative until tested on the corresponding devices.
        let memory = os_proc_available_memory()
        switch deviceTier(for: hardwareModel) {
        case .turbo:
            if memory >= 1_800_000_000 { return [.turbo, .small] }
            fallthrough
        case .small: return memory >= 850_000_000 ? [.small] : []
        case .base: return []
        }
        #else
        return []
        #endif
    }

    static var hasEligibleEnhancedModel: Bool {
        eligibleEnhancedTiers.contains { $0.installedURL != nil }
    }

    private static var modelCandidates: [URL] {
        [WeightTier.base.installedURL].compactMap { $0 }
    }

    /// Available as soon as the corresponding files have passed verification.
    static var isAvailable: Bool {
        #if canImport(whisper)
        return !modelCandidates.isEmpty || hasEligibleEnhancedModel
        #else
        return false
        #endif
    }

    /// Charge le modèle en arrière-plan (quelques secondes la première fois).
    func prepare() {
        queue.async { [weak self] in
            _ = self?.loadIfNeeded()
        }
    }

    /// Libère la mémoire quand la traduction en direct est fermée.
    func release() {
        queue.async { [weak self] in
            #if canImport(whisper)
            if let context = self?.context {
                whisper_free(context)
            }
            #endif
            self?.context = nil
            self?.contextTier = .base
            self?.failedEnhancedTiers.removeAll()
        }
    }

    /// Transcrit un extrait 16 kHz mono. `language` : "he", "fr", "en" ou `nil` (détection automatique).
    func transcribe(_ samples: [Float], language: String?, skipIfBusy: Bool = false) async -> String? {
        guard !samples.isEmpty else { return nil }
        lock.lock()
        // This includes running and queued finals; a completed job must not
        // mark the recognizer idle while another sentence still awaits inference.
        if skipIfBusy && pendingInferences > 0 {
            lock.unlock()
            return nil
        }
        pendingInferences += 1
        lock.unlock()

        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                let text = self?.runInference(samples, language: language)
                if let self {
                    self.lock.lock()
                    self.pendingInferences -= 1
                    self.lock.unlock()
                }
                continuation.resume(returning: text)
            }
        }
    }

    // MARK: Moteur (file `queue` uniquement)

    private func loadIfNeeded() -> Bool {
        #if canImport(whisper)
        let background = Self.isAppInBackground
        if let loaded = context {
            #if targetEnvironment(simulator)
            return true
            #else
            // Écran éteint avec un modèle GPU → recharger sur processeur.
            // Retour au premier plan avec un modèle processeur → recharger sur GPU (plus rapide).
            let thermal = ProcessInfo.processInfo.thermalState
            let enhancedTooHotOrLowPower = contextTier != .base &&
                (thermal == .serious || thermal == .critical || ProcessInfo.processInfo.isLowPowerModeEnabled)
            let mustSwitch = (background && contextUsesGPU) || (!background && !contextUsesGPU && !gpuUnavailable)
                || enhancedTooHotOrLowPower
            if !mustSwitch { return true }
            whisper_free(loaded)
            context = nil
            #endif
        }
        func load(_ url: URL, useGPU: Bool, flashAttention: Bool) -> OpaquePointer? {
            var params = whisper_context_default_params()
            params.use_gpu = useGPU
            params.flash_attn = flashAttention
            return whisper_init_from_file_with_params(url.path, params)
        }

        #if !targetEnvironment(simulator)
        if !gpuUnavailable {
            for tier in Self.eligibleEnhancedTiers where !failedEnhancedTiers.contains(tier) {
                guard let url = tier.installedURL else { continue }
                if let gpu = load(url, useGPU: true, flashAttention: true)
                        ?? load(url, useGPU: true, flashAttention: false) {
                    context = gpu
                    contextUsesGPU = true
                    contextTier = tier
                    return true
                }
                failedEnhancedTiers.insert(tier)
            }
        }
        #endif
        contextTier = .base
        for url in Self.modelCandidates {
            #if targetEnvironment(simulator)
            if let cpu = load(url, useGPU: false, flashAttention: false) {
                context = cpu
                return true
            }
            #else
            if !background, !gpuUnavailable,
               let gpu = load(url, useGPU: true, flashAttention: true)
                    ?? load(url, useGPU: true, flashAttention: false) {
                context = gpu
                contextUsesGPU = true
                return true
            }
            if let cpu = load(url, useGPU: false, flashAttention: false) {
                context = cpu
                contextUsesGPU = false
                if !background { gpuUnavailable = true }
                return true
            }
            #endif
        }
        return false
        #else
        return false
        #endif
    }

    private func runInference(_ audio: [Float], language: String?) -> String? {
        #if canImport(whisper)
        guard loadIfNeeded(), let context = context else { return nil }

        let thermal = ProcessInfo.processInfo.thermalState
        let maxThreads = (thermal == .serious || thermal == .critical) ? 1 :
            (ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 3)
        let threadCount = Int32(max(1, min(maxThreads, ProcessInfo.processInfo.activeProcessorCount - 1)))
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.print_realtime = false
        params.print_progress = false
        params.print_timestamps = false
        params.print_special = false
        params.translate = false
        params.no_context = true
        params.single_segment = false
        params.n_threads = threadCount
        params.temperature_inc = -1

        let result: Int32 = (language ?? "auto").withCString { languagePointer in
            params.language = languagePointer
            return audio.withUnsafeBufferPointer { pointer in
                whisper_full(context, params, pointer.baseAddress, Int32(audio.count))
            }
        }
        guard result == 0 else {
            if contextTier != .base {
                // Try the same phrase on the next lighter model. Each failed
                // tier is excluded for this session, so only two retries are possible.
                failedEnhancedTiers.insert(contextTier)
                whisper_free(context)
                self.context = nil
                self.contextTier = .base
                return runInference(audio, language: language)
            }
            return nil
        }

        var pieces: [String] = []
        let count = whisper_full_n_segments(context)
        if count > 0 {
            for index in 0..<count {
                if let cText = whisper_full_get_segment_text(context, index) {
                    let text = String(cString: cText).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && !whisperIsNonSpeechAnnotation(text) { pieces.append(text) }
                }
            }
        }
        let text = pieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.isHallucination(text) ? nil : text
        #else
        return nil
        #endif
    }

    /// Filtre les phrases fantômes que Whisper invente parfois sur du silence.
    private static func isHallucination(_ text: String) -> Bool {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if cleaned.isEmpty { return true }
        let lower = cleaned.lowercased()
        let ghosts = [
            "sous-titres réalisés par", "sous-titrage", "merci d'avoir regardé",
            "thank you for watching", "thanks for watching", "תודה רבה שצפיתם", "תודה שצפיתם"
        ]
        return ghosts.contains { lower.contains($0) }
    }
}
