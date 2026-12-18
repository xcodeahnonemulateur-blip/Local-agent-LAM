import Foundation
import AVFoundation
import Combine
import WatchConnectivity
import UIKit
import UserNotifications
import CoreMIDI

/// Pont WatchConnectivity pour Sarahia Watch 1.0.0.
/// Le micro de l'iPhone n'est jamais ouvert quand la montre est la source.
final class SarahWatchBridge: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = SarahWatchBridge()

    @Published private(set) var isWatchInstalled = false
    @Published private(set) var isWatchReachable = false

    private let pianoInput = SarahPianoMIDIInput()
    private var launchNoticeSessionAt: TimeInterval?
    private var noticeInFlightForSessionAt: TimeInterval?
    private var failedNoticeSessionAt: TimeInterval?
    private static let stopTimestampKey = "sarah.translateLive.watch.stopTimestamp"
    private var suppressedLaunchAt = UserDefaults.standard.double(forKey: SarahWatchBridge.stopTimestampKey) {
        didSet { UserDefaults.standard.set(suppressedLaunchAt, forKey: Self.stopTimestampKey) }
    }
    private var activeWatchRequestAt: TimeInterval? {
        didSet {
            if activeWatchRequestAt != oldValue {
                latestWatchTranscript = nil
                latestLanguageRequestAt = 0
            }
        }
    }
    private var latestLanguageRequestAt: TimeInterval = 0
    private var latestWatchTranscript: [String: String]?
    private var lastNotificationTapAt: TimeInterval = 0
    private let watchLaunchNoticeID = "watch-translation-start"

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        updateStatus(session)
        NotificationCenter.default.addObserver(
            self, selector: #selector(phoneDidBecomeActive(_:)),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func phoneDidBecomeActive(_ notification: Notification) {
        resumePendingNotification()
    }

    private func updateStatus(_ session: WCSession) {
        let installed = session.isPaired && session.isWatchAppInstalled
        DispatchQueue.main.async {
            self.isWatchInstalled = installed
            self.isWatchReachable = installed && session.isReachable
        }
    }

    var watchInstalledNow: Bool {
        WCSession.isSupported() && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }

    func requestStart() -> Bool {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return false }
        let requestedAt = Date().timeIntervalSince1970
        WCSession.default.sendMessage(["type": "iphone.start", "requestedAt": requestedAt], replyHandler: nil) { error in
            DispatchQueue.main.async {
                LiveTranslationSession.shared.setWatchError("Liaison Apple Watch : \(error.localizedDescription)")
            }
        }
        return true
    }

    func requestStop() {
        let stoppedAt = Date().timeIntervalSince1970
        suppressedLaunchAt = max(suppressedLaunchAt, stoppedAt)
        activeWatchRequestAt = nil
        pendingNotification = nil
        removeLaunchNotice()
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        let message: [String: Any] = ["type": "iphone.stop", "stoppedAt": stoppedAt]
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil, errorHandler: { _ in
                session.transferUserInfo(message)
            })
        } else {
            session.transferUserInfo(message)
        }
    }

    func sendTranscript(hebrew: String, french: String) {
        let pair = LiveTranslationSession.shared.languagePair
        let payload = ["type": "phone.transcript", "he": hebrew, "fr": french,
                       "updatedAt": String(Date().timeIntervalSince1970),
                       "sourceLanguage": pair.sourceLanguage, "targetLanguage": pair.targetLanguage]
        latestWatchTranscript = payload
        // Phone-to-Watch interactive delivery can drop when the display goes dark.
        // The next Watch-initiated audio receipt also carries the latest text.
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                 error: Error?) {
        updateStatus(session)
        DispatchQueue.main.async { SarahPushRelayClient.shared.syncWatchCredentials() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        DispatchQueue.main.async { self.pianoInput.stop() }
        updateStatus(session)
    }

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        updateStatus(session)
        if !session.isReachable {
            DispatchQueue.main.async {
                LiveTranslationSession.shared.watchDisconnected()
            }
        }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        updateStatus(session)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let type = userInfo["type"] as? String else { return }
        if type == "piano.stop" {
            handlePianoStop(userInfo)
        } else if type == "watch.stop" {
            handleStop(userInfo)
        } else if (type == "watch.start" || type == "watch.resume"),
                  userInfo["mode"] as? String == "translate",
                  let sent = userInfo["requestedAt"] as? Double {
            let sessionAt = (userInfo["sessionStartedAt"] as? Double) ?? (type == "watch.resume" ? 0 : sent)
            // Queued transfers may arrive on a later launch. They are only a notice
            // fallback, never authority to start a session or present its screen.
            DispatchQueue.main.async {
                let live = LiveTranslationSession.shared
                guard UIApplication.shared.applicationState != .active,
                      !(live.isActive && live.microphoneSource == .watch),
                      self.isFreshRequest(sent), sessionAt.isFinite, sessionAt > self.suppressedLaunchAt,
                      sessionAt <= sent + 1,
                      self.activeWatchRequestAt.map({ sessionAt >= $0 }) ?? true else { return }
                self.scheduleLocalLaunchNotice(voice: userInfo["voice"] as? Bool, requestedAt: sent, sessionAt: sessionAt)
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let type = message["type"] as? String
        if type == "piano.stop" { handlePianoStop(message) }
        if type == "watch.stop" { handleStop(message) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        let type = message["type"] as? String
        if type == "piano.start" {
            DispatchQueue.main.async {
                guard let tokenText = message["pianoID"] as? String,
                      let token = UUID(uuidString: tokenText) else { replyHandler(["accepted": false]); return }
                replyHandler(self.pianoInput.start(token, session: session))
            }
            return
        }
        if (type == "watch.start" || type == "watch.resume"),
           message["mode"] as? String == "translate" {
            DispatchQueue.main.async {
                replyHandler(self.prepareTranslation(message, isResume: type == "watch.resume"))
            }
            return
        }
        if type == "watch.languages" {
            DispatchQueue.main.async {
                replyHandler(self.changeWatchLanguages(message, session: session))
            }
            return
        }
        if type == "watch.voice", let enabled = message["enabled"] as? Bool {
            DispatchQueue.main.async {
                let live = LiveTranslationSession.shared
                guard live.isActive && live.microphoneSource == .watch else {
                    replyHandler(["ready": false])
                    return
                }
                if live.languagePair.isVoiceEnabled != enabled { live.toggleVoice() }
                replyHandler(["enabled": live.languagePair.isVoiceEnabled])
            }
            return
        }
        if type == "watch.stop" { handleStop(message) }
        replyHandler(["text": "iPhone connecté"])
    }

    private func changeWatchLanguages(_ message: [String: Any], session: WCSession) -> [String: Any] {
        let supported = ["he", "fr", "en"]
        let live = LiveTranslationSession.shared
        guard session.isPaired, session.isWatchAppInstalled, session.isReachable,
              live.isActive, live.microphoneSource == .watch,
              let id = message["id"] as? String, UUID(uuidString: id) != nil,
              let requestedAt = message["requestedAt"] as? Double,
              let sessionAt = message["sessionStartedAt"] as? Double,
              sessionAt == activeWatchRequestAt, sessionAt > suppressedLaunchAt,
              isFreshRequest(requestedAt), requestedAt >= sessionAt,
              requestedAt > latestLanguageRequestAt,
              let source = message["source"] as? String, supported.contains(source),
              let target = message["target"] as? String, supported.contains(target), source != target,
              message["previousSource"] as? String == live.languagePair.sourceLanguage,
              message["previousTarget"] as? String == live.languagePair.targetLanguage else {
            return ["accepted": false]
        }
        latestLanguageRequestAt = requestedAt
        latestWatchTranscript = nil
        var pair = live.languagePair
        pair.sourceLanguage = source
        pair.targetLanguage = target
        // Reconfigure the iPhone recognition pipeline, not the Watch capture or its session.
        live.setLanguages(pair)
        return ["accepted": true, "id": id, "sessionStartedAt": sessionAt,
                "changedAt": Date().timeIntervalSince1970,
                "sourceLanguage": pair.sourceLanguage, "targetLanguage": pair.targetLanguage]
    }

    private func handlePianoStop(_ message: [String: Any]) {
        guard let value = message["pianoID"] as? String, let token = UUID(uuidString: value) else { return }
        DispatchQueue.main.async { self.pianoInput.stop(token: token) }
    }

    private func handleStop(_ message: [String: Any]) {
        DispatchQueue.main.async {
            let now = Date().timeIntervalSince1970
            let stoppedAt = message["stoppedAt"] as? Double ?? now
            guard stoppedAt.isFinite, stoppedAt <= now + 15,
                  self.activeWatchRequestAt.map({ stoppedAt >= $0 }) ?? true,
                  stoppedAt > self.suppressedLaunchAt else { return }

            self.suppressedLaunchAt = stoppedAt
            self.activeWatchRequestAt = nil
            self.pendingNotification = nil
            self.removeLaunchNotice()
            let live = LiveTranslationSession.shared
            if live.isActive && live.microphoneSource == .watch { live.stop(notifyWatch: false) }
        }
    }

    func sendStatus(_ text: String) {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["type": "phone.status", "text": text],
                                      replyHandler: nil, errorHandler: nil)
    }

    private func isValidWatchPCM(_ data: Data) -> Bool {
        // 'SAR1' = signed PCM16 LE, 16 kHz, mono. Keep the existing wire format.
        data.count > 4 && data.count <= 65_536 && (data.count - 4) % 2 == 0
            && data.prefix(4).elementsEqual([0x53, 0x41, 0x52, 0x31])
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard isValidWatchPCM(messageData) else { return }
        DispatchQueue.main.async {
            LiveTranslationSession.shared.ingestWatchPCM(messageData)
        }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                 replyHandler: @escaping (Data) -> Void) {
        guard isValidWatchPCM(messageData) else {
            replyHandler(Data())
            return
        }
        DispatchQueue.main.async {
            let receipt = LiveTranslationSession.shared.ingestWatchPCM(messageData)
            var reply = Data([receipt.rawValue])
            if receipt == .consumed, let transcript = self.latestWatchTranscript,
               let json = try? JSONSerialization.data(withJSONObject: transcript), json.count <= 8_192 {
                reply.append(json)
            }
            replyHandler(reply)
        }
    }

    private var pendingNotification: [AnyHashable: Any]?

    // Notification callbacks may run during cold UIScene creation, before the app is active.
    func resumeTranslationFromNotification(_ info: [AnyHashable: Any]) {
        guard info["watchTranslation"] as? Bool == true,
              let sent = info["requestedAt"] as? Double, isFreshRequest(sent) else { return }
        let sessionAt = (info["sessionStartedAt"] as? Double) ?? sent
        guard sessionAt.isFinite, sessionAt > 0, sessionAt <= sent + 1,
              sessionAt > suppressedLaunchAt, sent > lastNotificationTapAt,
              activeWatchRequestAt.map({ sessionAt >= $0 }) ?? true else { return }
        guard UIApplication.shared.applicationState == .active else {
            let existing = pendingNotification?["requestedAt"] as? Double ?? 0
            if sent >= existing { pendingNotification = info }
            return
        }
        lastNotificationTapAt = sent
        pendingNotification = nil
        removeLaunchNotice()
        // A tap must navigate even if WatchConnectivity has not retried Start yet.
        // Do not open the iPhone microphone or manufacture a Watch session here.
        NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil,
                                        userInfo: ["watchNotificationTap": true])
        // Existing Watch sessions still resolve via watch.start/watch.resume.
    }

    func resumePendingNotification() {
        guard UIApplication.shared.applicationState == .active,
              let info = pendingNotification else { return }
        pendingNotification = nil
        resumeTranslationFromNotification(info)
    }

    private func isFreshRequest(_ requestedAt: Double) -> Bool {
        let age = Date().timeIntervalSince1970 - requestedAt
        return requestedAt.isFinite && age >= -15 && age < 120
    }

    private func removeLaunchNotice() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [watchLaunchNoticeID])
        center.removeDeliveredNotifications(withIdentifiers: [watchLaunchNoticeID])
        launchNoticeSessionAt = nil
        noticeInFlightForSessionAt = nil
        failedNoticeSessionAt = nil
    }

    private func watchNoticeImage() -> UNNotificationAttachment? {
        guard let data = UIImage(named: "WatchTranslateNotice")?.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-translate-" + UUID().uuidString)
            .appendingPathExtension("png")
        do {
            try data.write(to: url, options: .atomic)
            return try UNNotificationAttachment(identifier: "translate-live-watch", url: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil // A text-only notification is better than no prompt.
        }
    }

    private func scheduleLocalLaunchNotice(voice: Bool?, requestedAt: Double, sessionAt: Double) {
        guard launchNoticeSessionAt != sessionAt, failedNoticeSessionAt != sessionAt,
              noticeInFlightForSessionAt == nil else { return }
        noticeInFlightForSessionAt = sessionAt
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard self.noticeInFlightForSessionAt == sessionAt else { return }
                guard self.isFreshRequest(requestedAt), sessionAt > self.suppressedLaunchAt,
                      UIApplication.shared.applicationState != .active else {
                    self.noticeInFlightForSessionAt = nil
                    return
                }
                guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus),
                      settings.alertSetting == .enabled || settings.lockScreenSetting == .enabled
                        || settings.notificationCenterSetting == .enabled else {
                    self.noticeInFlightForSessionAt = nil
                    self.failedNoticeSessionAt = sessionAt
                    self.sendStatus("Ouvre LAM et autorise ses notifications dans Réglages sur l’iPhone.")
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "Translate Live"
                content.body = "Ta montre est prête. Touche ici pour lancer la traduction."
                if let watchImage = self.watchNoticeImage() { content.attachments = [watchImage] }
                content.sound = .default
                content.interruptionLevel = .active
                content.userInfo = ["watchTranslation": true, "requestedAt": requestedAt,
                                    "sessionStartedAt": sessionAt]
                if let voice { content.userInfo["voice"] = voice }
                center.add(UNNotificationRequest(identifier: self.watchLaunchNoticeID, content: content, trigger: nil)) { error in
                    DispatchQueue.main.async {
                        guard self.noticeInFlightForSessionAt == sessionAt else { return }
                        self.noticeInFlightForSessionAt = nil
                        guard self.isFreshRequest(requestedAt), sessionAt > self.suppressedLaunchAt,
                              UIApplication.shared.applicationState != .active else {
                            self.removeLaunchNotice()
                            return
                        }
                        if error == nil {
                            self.launchNoticeSessionAt = sessionAt
                        } else {
                            self.failedNoticeSessionAt = sessionAt
                            self.sendStatus("Notification indisponible. Ouvre LAM sur l’iPhone.")
                        }
                    }
                }
            }
        }
    }

    private func readinessReply(_ live: LiveTranslationSession) -> [String: Any] {
        guard LiveSpeechTranslationPipeline.shared.isRecognitionReady else {
            return ["ready": false, "text": "Reconnaissance vocale en préparation sur l’iPhone…"]
        }
        let pair = live.languagePair
        return ["ready": true, "sourceLanguage": pair.sourceLanguage, "targetLanguage": pair.targetLanguage,
                "languageSnapshotAt": Date().timeIntervalSince1970]
    }

    private func prepareTranslation(_ message: [String: Any], isResume: Bool) -> [String: Any] {
        let now = Date().timeIntervalSince1970
        // Old Watch builds do not timestamp interactive start messages.
        let requestedAt = (message["requestedAt"] as? Double) ?? (isResume ? 0 : now)
        let sessionAt = (message["sessionStartedAt"] as? Double) ?? (isResume ? 0 : requestedAt)
        let live = LiveTranslationSession.shared
        guard isFreshRequest(requestedAt), sessionAt.isFinite, sessionAt > 0,
              sessionAt <= requestedAt + 1 else {
            return ["ready": false, "text": "Nouvelle demande nécessaire sur la montre."]
        }
        guard sessionAt > suppressedLaunchAt,
              activeWatchRequestAt.map({ sessionAt >= $0 }) ?? true else {
            return ["ready": false, "terminal": true, "text": "Cette session a été arrêtée."]
        }
        if live.isActive && live.microphoneSource == .watch {
            activeWatchRequestAt = sessionAt
            return readinessReply(live)
        }
        // Do not steal the active phone microphone on an automatic reconnect.
        if isResume && live.isActive {
            return ["ready": false, "text": "Une traduction iPhone est déjà active. Arrête-la pour connecter la montre."]
        }
        guard UIApplication.shared.applicationState == .active else {
            scheduleLocalLaunchNotice(voice: message["voice"] as? Bool, requestedAt: requestedAt, sessionAt: sessionAt)
            return ["ready": false, "needsForeground": true,
                    "localNoticeRequested": noticeInFlightForSessionAt == sessionAt || launchNoticeSessionAt == sessionAt,
                    "text": "Vérifie la notification ou ouvre LAM sur l’iPhone."]
        }
        if live.isActive {
            live.stop(notifyWatch: false)
        }
        var pair = live.languagePair
        // A Watch continuing an existing session can restore that session after a cold launch.
        if isResume, let source = message["sourceLanguage"] as? String,
           let target = message["targetLanguage"] as? String,
           source != target, ["he", "fr", "en"].contains(source), ["he", "fr", "en"].contains(target) {
            pair.sourceLanguage = source
            pair.targetLanguage = target
        }
        if let voice = message["voice"] as? Bool { pair.isVoiceEnabled = voice }
        live.setLanguages(pair)
        live.startFromWatch()
        guard live.isActive && live.microphoneSource == .watch else {
            return ["ready": false, "text": "Moteur indisponible. Réessaie."]
        }
        activeWatchRequestAt = sessionAt
        pendingNotification = nil
        removeLaunchNotice()
        NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
        return readinessReply(live)
    }
}

/** A local MIDI 1.0 session. No audio capture, network or alteration of Translate Live. */
final class SarahPianoMIDIInput {
    private var token: UUID?
    private var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private var sources = Set<MIDIEndpointRef>()
    private var closed: [UUID] = []
    private var idleLease: DispatchWorkItem?
    private var packet = 0
    private var score: LAMPianoScore.Selection?

    // All session state is confined to the main queue. A per-start token rejects old MIDI callbacks.
    func start(_ request: UUID, session: WCSession) -> [String: Any] {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              !closed.contains(request) else { return ["accepted": false] }
        if token == request {
            refreshSources(session, report: false)
            renewLease(request, session: session)
            return pianoConfiguration
        }
        stop()
        var newClient: MIDIClientRef = 0
        let madeClient = MIDIClientCreateWithBlock("LAM Piano Live" as CFString, &newClient) { [weak self, weak session] _ in
            DispatchQueue.main.async {
                guard let self, let session, self.token == request else { return }
                self.refreshSources(session, report: true)
            }
        }
        guard madeClient == noErr else { return ["accepted": false] }
        var newPort: MIDIPortRef = 0
        guard let midi1 = MIDIProtocolID(rawValue: 1) else { MIDIClientDispose(newClient); return ["accepted": false] }
        let madePort = MIDIInputPortCreateWithProtocol(newClient, "LAM Piano Notes" as CFString, midi1, &newPort) { [weak self, weak session] list, _ in
            let notes = Self.noteOns(in: list)
            guard !notes.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, let session, self.token == request, session.isReachable else { return }
                self.packet += 1
                self.renewLease(request, session: session)
                session.sendMessage(["type": "piano.notes", "pianoID": request.uuidString,
                                     "packet": self.packet, "notes": notes], replyHandler: nil, errorHandler: nil)
            }
        }
        guard madePort == noErr else { MIDIClientDispose(newClient); return ["accepted": false] }
        token = request
        score = LAMPianoScore.saved
        packet = 0
        client = newClient
        port = newPort
        refreshSources(session, report: false)
        renewLease(request, session: session)
        return pianoConfiguration
    }

    private var pianoConfiguration: [String: Any] {
        ["accepted": true, "sources": sources.count, "packet": packet,
         "targets": score?.pitches ?? LAMPianoScore.sample,
         "scoreTitle": score?.title ?? ""]
    }

    func stop(token request: UUID? = nil) {
        if let closing = request ?? token, !closed.contains(closing) {
            closed.append(closing)
            if closed.count > 16 { closed.removeFirst() }
        }
        guard request == nil || request == token else { return }
        token = nil
        score = nil
        idleLease?.cancel()
        idleLease = nil
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
        port = 0
        client = 0
        sources.removeAll()
    }

    private func renewLease(_ request: UUID, session: WCSession) {
        idleLease?.cancel()
        // Dispose stale subscriptions if a Watch leaves without being able to send Stop.
        let lease = DispatchWorkItem { [weak self, weak session] in
            guard let self, self.token == request else { return }
            if let session, session.isReachable {
                session.sendMessage(["type": "piano.expired", "pianoID": request.uuidString], replyHandler: nil, errorHandler: nil)
            }
            // Let the same Watch resume this exercise if it was simply idle.
            self.stop()
            self.closed.removeAll { $0 == request }
        }
        idleLease = lease
        DispatchQueue.main.asyncAfter(deadline: .now() + 600, execute: lease)
    }

    private func refreshSources(_ session: WCSession, report: Bool) {
        guard port != 0, let token else { return }
        let existing = Set((0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != 0 })
        let before = sources
        for source in sources.subtracting(existing) {
            MIDIPortDisconnectSource(port, source)
            sources.remove(source)
        }
        for source in existing.subtracting(sources) {
            if MIDIPortConnectSource(port, source, nil) == noErr { sources.insert(source) }
        }
        if report, before != sources, session.isReachable {
            session.sendMessage(["type": "piano.status", "pianoID": token.uuidString,
                                 "sources": sources.count], replyHandler: nil, errorHandler: nil)
        }
    }

    static func noteOns(in list: UnsafePointer<MIDIEventList>) -> [Int] {
        guard let packetOffset = MemoryLayout<MIDIEventList>.offset(of: \.packet),
              let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words) else { return [] }
        var packet = UnsafeRawPointer(list).advanced(by: packetOffset).assumingMemoryBound(to: MIDIEventPacket.self)
        var notes: [Int] = []
        for _ in 0..<list.pointee.numPackets {
            let count = Int(packet.pointee.wordCount)
            let data = UnsafeRawPointer(packet).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self)
            var cursor = 0
            while cursor < count && notes.count < 64 {
                let word = data[cursor]
                let type = Int(word >> 28)
                // UMP messages can span 32, 64, 96 or 128 bits. The size is fixed per type.
                let widths = [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4]
                let width = widths[type]
                guard cursor + width <= count else { break }
                if let midi = pianoNoteOn(word) { notes.append(midi) }
                cursor += width
            }
            if notes.count >= 64 { break }
            packet = UnsafePointer(MIDIEventPacketNext(packet))
        }
        return notes
    }
}

// One MIDI 1 channel-voice note-on word. Note-off, velocity zero and UMP non-notes do not advance a lesson.
private func pianoNoteOn(_ word: UInt32) -> Int? {
    guard word >> 28 == 2, (word >> 20) & 0xF == 9,
          word & 0xFF > 0, word & 0xFF < 128, ((word >> 8) & 0xFF) < 128 else { return nil }
    return Int((word >> 8) & 0x7F)
}

/** Bounded, local MusicXML subset for learning individual pitches. No external entities,
    rhythm grading, chords, repetitions or automatic photo/PDF transcription. */
enum LAMPianoScore {
    static let maxBytes = 512_000
    static let maxNotes = 256
    static let sample = [60, 62, 64]
    static let defaultsKey = "lam.piano.musicxml.v1"

    struct Selection {
        let title: String
        let pitches: [Int]
    }

    enum Invalid: LocalizedError {
        case format, limits, unsupported
        var errorDescription: String? {
            switch self {
            case .format: return "Ouvre un fichier MusicXML non compressé (.musicxml ou .xml)."
            case .limits: return "La partition dépasse 512 Ko ou 256 notes."
            case .unsupported: return "Pour ce premier exercice, choisis une seule mélodie sans accords, liaisons ni reprises."
            }
        }
    }

    static var saved: Selection? {
        guard let value = UserDefaults.standard.dictionary(forKey: defaultsKey),
              let title = value["title"] as? String, !title.isEmpty,
              let pitches = value["pitches"] as? [Int], !pitches.isEmpty,
              pitches.count <= maxNotes, pitches.allSatisfy({ (0...127).contains($0) }) else { return nil }
        return Selection(title: title, pitches: pitches)
    }

    static func parse(_ data: Data, title: String) throws -> Selection {
        guard data.count <= maxBytes else { throw Invalid.limits }
        guard let xml = String(data: data, encoding: .utf8),
              !xml.contains("\u{0000}"), !xml.uppercased().contains("<!ENTITY") else { throw Invalid.format }
        let receiver = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = receiver
        let parsed = parser.parse()
        if let failure = receiver.failure { throw failure }
        guard parsed, receiver.parts == 1, !receiver.notes.isEmpty else { throw Invalid.format }
        return Selection(title: String(title.prefix(72)), pitches: receiver.notes)
    }

    static func save(_ selection: Selection?) {
        if let selection {
            UserDefaults.standard.set(["title":selection.title, "pitches":selection.pitches], forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private var stack: [String] = []
        private var buffer = ""
        private var note: Note?
        private var voice: String?
        private(set) var notes: [Int] = []
        private(set) var failure: Invalid?
        private(set) var parts = 0

        private struct Note {
            var step: String?
            var octave: Int?
            var alter = 0
            var rest = false
        }

        private func reject(_ reason: Invalid, _ parser: XMLParser) {
            failure = reason
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            let parent = stack.last
            if (stack.isEmpty && elementName != "score-partwise") || stack.count > 40 {
                reject(.format, parser); return
            }
            if elementName == "part" && parent == "score-partwise" {
                parts += 1
                guard parts == 1 else { reject(.unsupported, parser); return }
            }
            if ["backup", "forward", "repeat", "ending", "transpose", "octave-shift"].contains(elementName)
                || (note != nil && ["chord", "grace", "cue", "tie", "unpitched"].contains(elementName)) {
                reject(.unsupported, parser); return
            }
            if elementName == "note" && parent == "measure" && stack.dropLast().last == "part" { note = Note() }
            if elementName == "rest" && parent == "note" { note?.rest = true }
            stack.append(elementName)
            buffer = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            _ = stack.popLast()
            let parent = stack.last
            let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = ""
            if elementName == "staves" && parent == "attributes", text != "1" {
                reject(.unsupported, parser); return
            }
            guard var current = note else { return }
            if parent == "pitch" {
                switch elementName {
                case "step": current.step = text
                case "octave": current.octave = Int(text)
                case "alter":
                    guard let alter = Double(text), alter.isFinite, (-2.0...2.0).contains(alter),
                          alter.rounded() == alter else { reject(.unsupported, parser); return }
                    current.alter = Int(alter)
                default: break
                }
                note = current
            }
            if elementName == "staff" && parent == "note" && text != "1" {
                reject(.unsupported, parser); return
            }
            if elementName == "voice" && parent == "note" {
                if let voice, voice != text { reject(.unsupported, parser); return }
                voice = text
            }
            guard elementName == "note", parent == "measure" else { return }
            note = nil
            guard !current.rest else { return }
            let semitones = ["C":0, "D":2, "E":4, "F":5, "G":7, "A":9, "B":11]
            guard let step = current.step, let offset = semitones[step],
                  let octave = current.octave, (-1...9).contains(octave) else { reject(.format, parser); return }
            let pitch = (octave + 1) * 12 + offset + current.alter
            guard (0...127).contains(pitch), notes.count < LAMPianoScore.maxNotes else { reject(.limits, parser); return }
            notes.append(pitch)
        }
    }
}
