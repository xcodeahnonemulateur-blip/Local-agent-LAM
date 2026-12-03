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

    private var lastLaunchNotice: Date?
    private var noticeInFlight = false
    private var suppressedLaunchAt: TimeInterval = 0
    private let watchLaunchNoticeID = "watch-translation-start"

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        updateStatus(session)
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
        WCSession.default.sendMessage(["type": "iphone.start"], replyHandler: nil) { error in
            DispatchQueue.main.async {
                LiveTranslationSession.shared.setWatchError("Liaison Apple Watch : \(error.localizedDescription)")
            }
        }
        return true
    }

    func requestStop() {
        let stoppedAt = Date().timeIntervalSince1970
        suppressedLaunchAt = max(suppressedLaunchAt, stoppedAt)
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
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        let pair = LiveTranslationSession.shared.languagePair
        WCSession.default.sendMessage(["type": "phone.transcript",
                                       "he": hebrew,
                                       "fr": french,
                                       "sourceLanguage": pair.sourceLanguage,
                                       "targetLanguage": pair.targetLanguage],
                                      replyHandler: nil, errorHandler: nil)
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
        if userInfo["type"] as? String == "watch.start" {
            guard let sent = userInfo["requestedAt"] as? Double,
                  abs(Date().timeIntervalSince1970 - sent) < 120 else { return }
        } else if userInfo["type"] as? String != "watch.stop" { return }
        handleMessage(userInfo)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleMessage(message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        if message["type"] as? String == "watch.start", message["mode"] as? String == "translate" {
            DispatchQueue.main.async {
                replyHandler(self.prepareTranslation(voice: message["voice"] as? Bool,
                                                    requestedAt: message["requestedAt"] as? Double))
            }
            return
        }
        if message["type"] as? String == "watch.voice", let enabled = message["enabled"] as? Bool {
            DispatchQueue.main.async {
                let live = LiveTranslationSession.shared
                if live.isActive && live.microphoneSource == .watch && live.languagePair.isVoiceEnabled != enabled {
                    live.toggleVoice()
                }
                replyHandler(["enabled": enabled])
            }
            return
        }
        replyHandler(["text": "iPhone connecté"])
        handleMessage(message)
    }

    private func handleMessage(_ message: [String: Any]) {
        guard let type = message["type"] as? String else { return }
        DispatchQueue.main.async {
            switch type {
            case "watch.start":
                // Le mode vocal de la Watch a une UI dédiée mais son dialogue
                // avec le LLM n'est pas encore branché dans ce premier prototype.
                guard (message["mode"] as? String) == "translate" else { return }
                _ = self.prepareTranslation(voice: message["voice"] as? Bool,
                                            requestedAt: message["requestedAt"] as? Double)
            case "watch.stop":
                let live = LiveTranslationSession.shared
                if let stoppedAt = message["stoppedAt"] as? Double,
                   stoppedAt < live.watchSessionStartedAt.timeIntervalSince1970 { return }
                self.suppressedLaunchAt = max(self.suppressedLaunchAt,
                    (message["stoppedAt"] as? Double) ?? Date().timeIntervalSince1970)
                self.pendingNotification = nil
                self.removeLaunchNotice()
                if live.microphoneSource == .watch {
                    live.stop(notifyWatch: false)
                }
            default: break
            }
        }
    }

    func sendStatus(_ text: String) {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["type": "phone.status", "text": text],
                                      replyHandler: nil, errorHandler: nil)
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        // 'SAR1' = PCM signé 16-bit LE / 16 kHz / 1 canal.
        guard messageData.count > 4,
              messageData.prefix(4).elementsEqual([0x53, 0x41, 0x52, 0x31]),
              (messageData.count - 4) % 2 == 0 else { return }
        DispatchQueue.main.async {
            LiveTranslationSession.shared.ingestWatchPCM(messageData)
        }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                 replyHandler: @escaping (Data) -> Void) {
        guard messageData.count > 4, messageData.count <= 65_536,
              messageData.prefix(4).elementsEqual([0x53, 0x41, 0x52, 0x31]),
              (messageData.count - 4) % 2 == 0 else {
            replyHandler(Data())
            return
        }
        DispatchQueue.main.async {
            LiveTranslationSession.shared.ingestWatchPCM(messageData)
            replyHandler(Data([1]))
        }
    }

    private var pendingNotification: [AnyHashable: Any]?

    // Notification callbacks may run during cold UIScene creation, before the app is active.
    func resumeTranslationFromNotification(_ info: [AnyHashable: Any]) {
        guard info["watchTranslation"] as? Bool == true,
              let sent = info["requestedAt"] as? Double,
              isFreshStart(sent) else { return }
        guard UIApplication.shared.applicationState == .active else {
            pendingNotification = info
            return
        }
        let live = LiveTranslationSession.shared
        if live.isActive && live.microphoneSource == .watch {
            NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
        } else if !requestStart() {
            // The Watch keeps retrying independently. The phone must not start its own mic.
            live.setWatchError("Garde Translate Live ouvert sur ta montre pour reprendre.")
        }
    }

    func resumePendingNotification() {
        guard let info = pendingNotification else { return }
        pendingNotification = nil
        resumeTranslationFromNotification(info)
    }

    private func isFreshStart(_ requestedAt: Double) -> Bool {
        requestedAt > suppressedLaunchAt && abs(Date().timeIntervalSince1970 - requestedAt) < 120
    }

    private func removeLaunchNotice() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [watchLaunchNoticeID])
        center.removeDeliveredNotifications(withIdentifiers: [watchLaunchNoticeID])
        lastLaunchNotice = nil
    }

    private func scheduleLocalLaunchNotice(voice: Bool?, requestedAt: Double) {
        guard !noticeInFlight,
              lastLaunchNotice.map({ Date().timeIntervalSince($0) > 45 }) ?? true else { return }
        noticeInFlight = true
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard self.isFreshStart(requestedAt), UIApplication.shared.applicationState != .active else {
                    self.noticeInFlight = false
                    return
                }
                guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
                    self.noticeInFlight = false
                    self.sendStatus("Ouvre LAM et autorise ses notifications dans Réglages sur l’iPhone.")
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "Local Agent LAM · Translate Live"
                content.body = "Ta montre attend l’iPhone. Touche cette notification pour reprendre la traduction."
                content.sound = .default
                content.interruptionLevel = .active
                content.userInfo = ["watchTranslation": true, "requestedAt": requestedAt]
                if let voice { content.userInfo["voice"] = voice }
                center.add(UNNotificationRequest(identifier: self.watchLaunchNoticeID, content: content, trigger: nil)) { error in
                    DispatchQueue.main.async {
                        self.noticeInFlight = false
                        guard self.isFreshStart(requestedAt), UIApplication.shared.applicationState != .active else {
                            self.removeLaunchNotice()
                            return
                        }
                        if error == nil {
                            self.lastLaunchNotice = Date()
                        } else {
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

    private func prepareTranslation(voice: Bool?, requestedAt: Double?) -> [String: Any] {
        // Old Watch builds do not timestamp interactive requests; keep that path compatible.
        let now = Date().timeIntervalSince1970
        let sent = requestedAt ?? now
        guard isFreshStart(sent) else {
            return ["ready": false, "text": "Demande expirée. Relance Translate Live."]
        }
        let live = LiveTranslationSession.shared
        if live.isActive && live.microphoneSource == .watch { return readinessReply(live) }
        // iOS may wake the receiver in the background without permitting
        // a long-running transcription session. Request foreground if needed.
        guard UIApplication.shared.applicationState == .active else {
            scheduleLocalLaunchNotice(voice: voice, requestedAt: sent)
            return ["ready": false, "text": "Vérifie la notification ou ouvre LAM sur l’iPhone."]
        }
        if live.isActive && live.microphoneSource != .watch {
            live.stop(notifyWatch: false)
        }
        var pair = live.languagePair
        if let voice { pair.isVoiceEnabled = voice }
        live.setLanguages(pair)
        live.startFromWatch()
        guard live.isActive && live.microphoneSource == .watch else {
            return ["ready": false, "text": "Moteur indisponible. Réessaie."]
        }
        removeLaunchNotice()
        NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
        return readinessReply(live)
    }
}
