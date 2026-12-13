import Foundation
import AVFoundation
import Combine
import WatchConnectivity
import UIKit
import UserNotifications

/// Pont WatchConnectivity pour Sarahia Watch 1.0.0.
/// Le micro de l'iPhone n'est jamais ouvert quand la montre est la source.
final class SarahWatchBridge: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = SarahWatchBridge()

    @Published private(set) var isWatchInstalled = false
    @Published private(set) var isWatchReachable = false

    private var launchNoticeSessionAt: TimeInterval?
    private var noticeInFlightForSessionAt: TimeInterval?
    private var failedNoticeSessionAt: TimeInterval?
    private static let stopTimestampKey = "sarah.translateLive.watch.stopTimestamp"
    private var suppressedLaunchAt = UserDefaults.standard.double(forKey: SarahWatchBridge.stopTimestampKey) {
        didSet { UserDefaults.standard.set(suppressedLaunchAt, forKey: Self.stopTimestampKey) }
    }
    private var activeWatchRequestAt: TimeInterval? {
        didSet {
            if activeWatchRequestAt != oldValue { latestWatchTranscript = nil }
        }
    }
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
        if type == "watch.stop" {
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
        if message["type"] as? String == "watch.stop" { handleStop(message) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        let type = message["type"] as? String
        if (type == "watch.start" || type == "watch.resume"),
           message["mode"] as? String == "translate" {
            DispatchQueue.main.async {
                replyHandler(self.prepareTranslation(message, isResume: type == "watch.resume"))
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
        return ["ready": true, "sourceLanguage": pair.sourceLanguage, "targetLanguage": pair.targetLanguage]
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
