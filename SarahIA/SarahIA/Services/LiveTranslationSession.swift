import Foundation
import AVFoundation
import Combine
import UserNotifications
import Speech
#if canImport(UIKit)
import UIKit
#endif

/// Session de traduction en direct : micro → reconnaissance → traduction → voix.
/// Aucune notion d'appel : on ouvre l'écran, on parle, Sarah traduit.
public final class LiveTranslationSession: ObservableObject {

    public static let shared = LiveTranslationSession()

    @Published public private(set) var isActive = false
    @Published private(set) var recognitionNotice: String?
    @Published public private(set) var languagePair = LiveLanguagePair()
    @Published private(set) var englishAccent = LiveEnglishAccent.saved
    @Published var prioritizesContinuousWatchListening =
        UserDefaults.standard.object(forKey: "sarah.translateLive.continuousWatch") as? Bool ?? true {
        didSet { UserDefaults.standard.set(prioritizesContinuousWatchListening,
                                          forKey: "sarah.translateLive.continuousWatch") }
    }
    @Published public private(set) var items: [LiveTranscriptItem] = []
    @Published public private(set) var micEnergy: Float = 0
    @Published public private(set) var isMuted = false
    @Published public private(set) var lastError: String?

    private let audioEngine = AVAudioEngine()
    private(set) var headphonesOnly = false
    static var headphonesConnected: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }
    private let pipeline = LiveSpeechTranslationPipeline.shared
    // Conserver de longs sous-titres TV sans perdre chaque phrase précédente.
    private let maxItems = 600
    @Published public private(set) var microphoneSource: MicrophoneSource = .iphone

    public enum MicrophoneSource: String { case iphone = "iPhone", watch = "Apple Watch" }
    private(set) var watchSessionStartedAt = Date.distantPast
    private let watchLinkNotice = "En attente d’audio de l’Apple Watch…"
    private var lastWatchPacketUptime: TimeInterval = 0
    private var watchAudioMonitor: Timer?

    enum WatchAudioReceipt: UInt8 {
        case temporarilyUnavailable = 0
        case consumed = 1
        case resumeRequired = 2
    }
    // Invalide une autorisation micro qui arrive après la fermeture de la vue.
    private var startupEpoch = 0
    private var isStarting = false
    private var awaitingWatchStart = false

    /// Lu depuis le thread audio.
    private let muteLock = NSLock()
    private var audioThreadMuted = false

    /// Vrai quand l'écran est éteint ou que l'app est passée derrière une autre.
    private var isInBackground = false
    private static let lockScreenNotificationID = "sarah.live.translation"

    private init() {
        pipeline.onTranscriptItemUpdated = { [weak self] item in
            self?.upsert(item)
        }
        pipeline.onAudioEnergyLevel = { [weak self] level in
            self?.micEnergy = level
        }
        pipeline.onRecognitionNotice = { [weak self] notice in
            self?.recognitionNotice = notice
        }
        observeScreenAndAudioEvents()
    }

    // MARK: - Écran éteint / arrière-plan
    // La traduction doit continuer écran éteint (mode d'arrière-plan « audio » dans Info.plist).
    // iOS interdit la puce graphique (GPU) en arrière-plan : Whisper passe alors sur le processeur.
    // Si iOS coupe le micro (appel, Siri, changement d'écouteurs), on le relance tout seul.
    // Chaque phrase traduite écran éteint s'affiche dans une notification sur l'écran verrouillé.

    private func observeScreenAndAudioEvents() {
        #if canImport(UIKit)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isInBackground = true
            LiveWhisperTranscriber.setAppInBackground(true)
            self.keepAudioRunning()
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isInBackground = false
            LiveWhisperTranscriber.setAppInBackground(false)
            self.keepAudioRunning()
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.lockScreenNotificationID])
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.keepAudioRunning() }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.keepAudioRunning() }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isActive, self.microphoneSource == .iphone else { return }
            self.stopAudioEngine()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.keepAudioRunning() }
        }
        #endif
    }

    /// Relance la session audio et le micro iPhone s'ils se sont arrêtés pendant une traduction.
    private func keepAudioRunning() {
        guard isActive else { return }
        if microphoneSource == .watch {
            try? AVAudioSession.sharedInstance().setActive(true)
            return
        }
        if !audioEngine.isRunning {
            guard configureAudioSession() else { return }
            if startAudioEngine() {
                lastError = nil
            }
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }

    /// Affiche la dernière phrase traduite sur l'écran verrouillé (une seule notification, mise à jour).
    private func showOnLockScreen(_ item: LiveTranscriptItem) {
        let translated = item.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isInBackground, item.isSpeech, item.isFinal, !translated.isEmpty,
              translated != "…", !translated.hasPrefix("Traduction indisponible") else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(languagePair.sourceFlag) → \(languagePair.targetFlag)  Traduction en direct"
        content.body = translated
        content.subtitle = item.originalText
        content.threadIdentifier = Self.lockScreenNotificationID
        content.sound = nil
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .active
            content.relevanceScore = 1.0
        }
        let request = UNNotificationRequest(identifier: Self.lockScreenNotificationID, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// Moteur de reconnaissance actuellement utilisé (« Apple » ou « Whisper (hors ligne) »).
    public var recognitionModeLabel: String {
        pipeline.currentRecognitionMode.rawValue
    }

    // MARK: - Démarrage / arrêt

    public func start() {
        guard !isActive && !isStarting && !awaitingWatchStart else { return }
        // A Watch handoff can fall back to the phone only for this exact user request.
        if SarahWatchBridge.shared.isWatchReachable && SarahWatchBridge.shared.requestStart() {
            awaitingWatchStart = true
            startupEpoch &+= 1
            let epoch = startupEpoch
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.startupEpoch == epoch, self.awaitingWatchStart,
                      !self.isActive, !self.isStarting else { return }
                self.startPhone(voiceEnabled: self.languagePair.isVoiceEnabled)
            }
        } else {
            startPhone(voiceEnabled: languagePair.isVoiceEnabled)
        }
    }

    public func startPhone(voiceEnabled: Bool, preferWatch: Bool = false, headphonesOnly: Bool = false) {
        guard !isActive && !isStarting else { return }
        // Si l'app Watch est installée, la montre est prioritaire.
        // Si elle n'est pas joignable, ne pas activer le micro iPhone en secret.
        if preferWatch && SarahWatchBridge.shared.watchInstalledNow {
            guard !awaitingWatchStart else { return }
            if SarahWatchBridge.shared.requestStart() {
                awaitingWatchStart = true
                startupEpoch &+= 1
            } else {
                lastError = "Apple Watch détectée mais non joignable. Ouvre Sarahia sur la montre et garde l’iPhone actif."
            }
            return
        }
        if awaitingWatchStart {
            awaitingWatchStart = false
            // Prevent the late Watch command from taking over the phone fallback.
            SarahWatchBridge.shared.requestStop()
        }
        microphoneSource = .iphone
        self.headphonesOnly = headphonesOnly
        languagePair.isVoiceEnabled = voiceEnabled
        isStarting = true
        startupEpoch &+= 1
        let epoch = startupEpoch
        lastError = nil

        // Ferme le micro du chat avant d'ouvrir celui de la traduction.
        // Deux AVAudioEngine actifs étaient susceptibles de monopoliser l'entrée audio.
        MultiAgentVoiceManager.shared.stop()
        WhisperSpeechRecognizer.shared.stopListening()
        AudioSessionManager.shared.endContinuousVoiceSession()
        isMuted = false
        muteLock.lock()
        audioThreadMuted = false
        muteLock.unlock()

        requestMicrophonePermission { [weak self] granted in
            guard let self = self, self.startupEpoch == epoch else { return }
            self.isStarting = false
            guard granted else {
                self.lastError = "Autorise le micro dans Réglages > Sarah IA pour utiliser la traduction en direct."
                return
            }
            guard self.configureAudioSession() else { return }
            if self.headphonesOnly && !Self.headphonesConnected {
                self.languagePair.isVoiceEnabled = false
                self.lastError = "Écouteurs déconnectés : traduction en texte uniquement."
            }
            guard self.startAudioEngine() else {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                return
            }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
            self.pipeline.startPipeline(with: self.languagePair)
            self.isActive = true
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = true
            #endif
        }
    }

    /// Démarrage sans AVAudioEngine et sans micro iPhone.
    public func startFromWatch() {
        guard !isActive && !isStarting else { return }
        awaitingWatchStart = false
        startupEpoch &+= 1
        isStarting = false
        lastError = nil
        microphoneSource = .watch
        headphonesOnly = false
        watchSessionStartedAt = Date()
        isMuted = false
        muteLock.lock()
        audioThreadMuted = false
        muteLock.unlock()
        MultiAgentVoiceManager.shared.stop()
        WhisperSpeechRecognizer.shared.stopListening()
        AudioSessionManager.shared.endContinuousVoiceSession()
        // La sortie audio reste sur l'iPhone. Aucune demande d'entrée micro iPhone.
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            lastError = "Sortie audio iPhone : \(error.localizedDescription)"
        }
        pipeline.startPipeline(with: languagePair, allowAppleSpeechPrompt: false)
        isActive = true
        beginWatchAudioMonitor()
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    /// Called on main by WatchConnectivity. Never starts the phone microphone.
    @discardableResult
    func ingestWatchPCM(_ packet: Data) -> WatchAudioReceipt {
        guard isActive, microphoneSource == .watch else { return .resumeRequired }
        lastWatchPacketUptime = ProcessInfo.processInfo.systemUptime
        if lastError == watchLinkNotice { lastError = nil }

        muteLock.lock()
        let muted = audioThreadMuted
        muteLock.unlock()
        // The user explicitly muted: do not replay this audio when they unmute.
        guard !muted else { return .consumed }
        guard pipeline.isRecognitionReady else { return .temporarilyUnavailable }
        let bytes = [UInt8](packet.dropFirst(4))
        let count = bytes.count / 2
        guard count > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { return .temporarilyUnavailable }
        buffer.frameLength = AVAudioFrameCount(count)
        for n in 0..<count {
            let raw = UInt16(bytes[n * 2]) | (UInt16(bytes[n * 2 + 1]) << 8)
            samples[n] = Float(Int16(bitPattern: raw)) / 32_768.0
        }
        return pipeline.processMicrophoneBuffer(buffer) ? .consumed : .temporarilyUnavailable
    }

    private func beginWatchAudioMonitor() {
        watchAudioMonitor?.invalidate()
        lastWatchPacketUptime = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.watchDisconnected()
        }
        // UI/telemetry only. Never used to keep the app running.
        RunLoop.main.add(timer, forMode: .common)
        watchAudioMonitor = timer
    }

    public func setWatchError(_ message: String) {
        lastError = message
    }

    public func watchDisconnected() {
        // Phone-to-Watch reachability can disappear when the display sleeps; measure
        // incoming packets instead and preserve the session and its transcript.
        guard isActive, microphoneSource == .watch,
              ProcessInfo.processInfo.systemUptime - lastWatchPacketUptime >= 2 else { return }
        if micEnergy != 0 { micEnergy = 0 }
        if lastError == nil && pipeline.isRecognitionReady && !isMuted {
            lastError = watchLinkNotice
        }
    }

    public func stop() { stop(notifyWatch: true) }

    public func stop(notifyWatch: Bool) {
        startupEpoch &+= 1
        isStarting = false
        let cancelWatchHandoff = awaitingWatchStart
        awaitingWatchStart = false
        if notifyWatch && (cancelWatchHandoff || (isActive && microphoneSource == .watch)) {
            SarahWatchBridge.shared.requestStop()
        }
        guard isActive else { return }
        pipeline.stopPipeline()
        watchAudioMonitor?.invalidate()
        watchAudioMonitor = nil
        if microphoneSource != .watch {
            stopAudioEngine()
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isActive = false
        micEnergy = 0
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.lockScreenNotificationID])
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }

    public func clearTranscript() {
        items.removeAll()
    }

    // MARK: - Contrôles

    public func toggleMute() {
        HapticService.shared.buttonTap()
        isMuted.toggle()
        muteLock.lock()
        audioThreadMuted = isMuted
        muteLock.unlock()
        if isMuted { micEnergy = 0 }
    }

    public func toggleVoice() {
        HapticService.shared.buttonTap()
        if headphonesOnly && !Self.headphonesConnected && !languagePair.isVoiceEnabled {
            lastError = "Connectez vos écouteurs pour activer le son."
            return
        }
        languagePair.isVoiceEnabled.toggle()
        pipeline.updateLanguagePair(languagePair)
    }

    /// Inverse les langues (hébreu → français ⇄ français → hébreu).
    public func swapLanguages() {
        HapticService.shared.buttonTap()
        setLanguages(languagePair.swapped)
    }

    var englishAccentChoices: [String] {
        let speech = SFSpeechRecognizer.supportedLocales().map(\.identifier)
        let voices = AVSpeechSynthesisVoice.speechVoices().map(\.language)
        return LiveEnglishAccent.choices(speech + voices)
    }

    func setEnglishAccent(_ identifier: String) {
        guard let accent = LiveEnglishAccent.canonical(identifier), accent != englishAccent else { return }
        UserDefaults.standard.set(accent, forKey: LiveEnglishAccent.storageKey)
        englishAccent = accent
        // Changing pronunciation only does not reset in-flight source recognition.
        if isActive && languagePair.sourceLanguage == "en" {
            pipeline.startPipeline(with: languagePair, allowAppleSpeechPrompt: microphoneSource != .watch)
        }
    }

    public func setLanguages(_ pair: LiveLanguagePair) {
        languagePair = pair
        if isActive {
            pipeline.startPipeline(with: pair, allowAppleSpeechPrompt: microphoneSource != .watch)
        }
    }

    // MARK: - Transcription

    private func upsert(_ item: LiveTranscriptItem) {
        if microphoneSource == .watch {
            if item.isSpeech {
                // Les segments partiels sont envoyés aussi : la montre montre la parole
                // reconnue puis la traduction dès qu'elle est disponible.
                let notTranslated = item.translatedText == "…" || item.translatedText.hasPrefix("Téléchargement des langues")
                    || item.translatedText.hasPrefix("Traduction indisponible")
                let french = notTranslated ? "" : item.translatedText
                SarahWatchBridge.shared.sendTranscript(hebrew: item.originalText, french: french)
            } else {
                SarahWatchBridge.shared.sendStatus(item.originalText)
            }
        }
        showOnLockScreen(item)
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
            if items.count > maxItems {
                items.removeFirst(items.count - maxItems)
            }
        }
    }

    // MARK: - Audio

    private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            completion(true)
        case .denied:
            completion(false)
        default:
            session.requestRecordPermission { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    private func configureAudioSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            // HFP permet le micro des écouteurs ; A2DP permet la lecture de la
            // traduction dans les écouteurs avec le micro de l'iPhone.
            // Ce sont des routes iOS standards, pas une API AirPods privée.
            let hasAirPods = AirPodsTranslationSupport.connectedName != nil || headphonesOnly
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: headphonesOnly ? [.allowBluetooth, .allowBluetoothA2DP] : [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
            )
            // 20 ms : limite les réveils CPU et la chauffe sans dégrader les voix parlées.
            try? session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
            if hasAirPods,
               let phoneMicrophone = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                // Une personne près de l'iPhone doit être entendue, même si
                // l'utilisateur reçoit la traduction dans ses AirPods.
                do { try session.setPreferredInput(phoneMicrophone) }
                catch { print("⚠️ [Traduction] Micro iPhone indisponible : \(error.localizedDescription)") }
            }
            return true
        } catch {
            lastError = "Micro indisponible."
            print("⚠️ [Traduction] Session audio : \(error.localizedDescription)")
            return false
        }
    }

    private func startAudioEngine() -> Bool {
        if audioEngine.isRunning { return true }

        let inputNode = audioEngine.inputNode

        // Annulation d'écho et réduction de bruit d'iOS (à activer avant de lire le format)
        do {
            try inputNode.setVoiceProcessingEnabled(true)
        } catch {
            print("⚠️ [Traduction] Annulation d'écho indisponible : \(error.localizedDescription)")
        }

        // L'annulation d'écho d'iOS baisse fortement le volume des autres sons, y compris la voix
        // de Sarah : on désactive cette atténuation pour que la traduction reste bien audible.
        if #available(iOS 17.0, *) {
            inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }

        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            lastError = "Micro indisponible."
            return false
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.muteLock.lock()
            let muted = self.audioThreadMuted
            self.muteLock.unlock()
            guard !muted else { return }
            self.pipeline.processMicrophoneBuffer(buffer)
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
            return true
        } catch {
            inputNode.removeTap(onBus: 0)
            lastError = "Impossible de démarrer le micro : \(error.localizedDescription)"
            return false
        }
    }

    private func stopAudioEngine() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
    }
}
