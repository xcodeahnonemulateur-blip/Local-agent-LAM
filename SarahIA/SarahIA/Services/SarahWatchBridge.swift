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

    // Retained UI route, including when the SwiftUI root has not mounted yet.
    @Published private(set) var translationPresentationID: UUID?
    private(set) var presentationMayReconnect = true
    private var lastOpenedNotice: Double = 0
    private var lastLaunchNotice: Date?
    private var lastStoppedAt: Double = 0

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
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        let message: [String: Any] = ["type": "iphone.stop", "stoppedAt": Date().timeIntervalSince1970]
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil, errorHandler: { _ in
                session.transferUserInfo(message)
            })
        } else {
            session.transferUserInfo(message)
        }
    }

    func sendLanguage(_ source: String) {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["type": "phone.language", "source": source], replyHandler: nil, errorHandler: nil)
    }

    func sendTranscript(hebrew: String, french: String) {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["type": "phone.transcript",
                                       "he": hebrew,
                                       "fr": french,
                                       "source": LiveTranslationSession.shared.languagePair.sourceLanguage],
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
                if let sent = message["requestedAt"] as? Double,
                   (abs(Date().timeIntervalSince1970 - sent) >= 120 || sent <= self.lastStoppedAt) {
                    replyHandler(["ready": false, "text": "Demande expirée. Relance Translate Live."])
                    return
                }
                replyHandler(self.prepareTranslation(voice: message["voice"] as? Bool ?? true, source: message["source"] as? String ?? "he"))
            }
            return
        }
        if message["type"] as? String == "watch.language", let source = message["source"] as? String {
            DispatchQueue.main.async {
                let live = LiveTranslationSession.shared
                guard ["he", "fr"].contains(source), live.isActive, live.microphoneSource == .watch else {
                    replyHandler(["accepted": false]); return
                }
                live.setLanguages(LiveLanguagePair(sourceLanguage: source, targetLanguage: source == "he" ? "fr" : "he", isVoiceEnabled: live.languagePair.isVoiceEnabled))
                replyHandler(["accepted": true, "source": live.languagePair.sourceLanguage])
            }
            return
        }
        if message["type"] as? String == "watch.voice", let enabled = message["enabled"] as? Bool {
            DispatchQueue.main.async {
                let live = LiveTranslationSession.shared
                if live.isActive && live.microphoneSource == .watch && live.languagePair.isVoiceEnabled != enabled {
                    live.toggleVoice()
                }
                replyHandler(["enabled": live.languagePair.isVoiceEnabled])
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
                if let sent = message["requestedAt"] as? Double,
                   (abs(Date().timeIntervalSince1970 - sent) >= 120 || sent <= self.lastStoppedAt) { return }
                _ = self.prepareTranslation(voice: message["voice"] as? Bool ?? true, source: message["source"] as? String ?? "he")
            case "watch.stop":
                let live = LiveTranslationSession.shared
                if let stoppedAt = message["stoppedAt"] as? Double,
                   stoppedAt < live.watchSessionStartedAt.timeIntervalSince1970 { return }
                self.lastStoppedAt = max(self.lastStoppedAt, message["stoppedAt"] as? Double ?? Date().timeIntervalSince1970)
                self.pendingLaunchVoice = nil
                self.translationPresentationID = nil
                self.lastLaunchNotice = nil
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["watch-translation-start"])
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["watch-translation-start"])
                if live.microphoneSource == .watch {
                    live.stop(notifyWatch: false)
                }
            default: break
            }
        }
    }

    // Only the validated, exact-zone event from the iPhone presenter is forwarded.
    func forwardYoanAlert(id: String, cities: [String], kind: String, source: String, stamp: Double, test: Bool, ended: Bool) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        let wc = WCSession.default
        let payload: [String: Any] = ["type": "phone.yoan", "id": id, "cities": cities,
            "kind": kind, "source": source, "stamp": stamp, "test": test, "ended": ended]
        if wc.isReachable {
            wc.sendMessage(payload, replyHandler: nil, errorHandler: { _ in wc.transferUserInfo(payload) })
        } else { wc.transferUserInfo(payload) }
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

    // Presentation does not wait for a WatchConnectivity handshake.
    private func requestTranslationPresentation(mayReconnect: Bool = true) {
        presentationMayReconnect = mayReconnect
        if translationPresentationID == nil { translationPresentationID = UUID() }
    }

    func consumeTranslationPresentation(_ id: UUID) {
        guard translationPresentationID == id else { return }
        translationPresentationID = nil
    }

    // Both scene connectionOptions and the notification delegate can deliver the
    // same response on cold launch. Keep a single route, not two presentations.
    func resumeTranslationFromNotification(_ info: [AnyHashable: Any]) {
        guard info["watchTranslation"] as? Bool == true,
              let sent = info["requestedAt"] as? Double,
              sent > lastOpenedNotice else { return }
        lastOpenedNotice = sent
        let live = LiveTranslationSession.shared
        let voice = info["voice"] as? Bool ?? true
        let fresh = abs(Date().timeIntervalSince1970 - sent) < 120 && sent > lastStoppedAt
        let alreadyActive = live.isActive && live.microphoneSource == .watch
        // Even a stale notification opens the right screen; it must not restart
        // a stopped or expired microphone request.
        if !alreadyActive && !live.isActive {
            live.setLanguages(LiveLanguagePair(sourceLanguage: "he", targetLanguage: "fr", isVoiceEnabled: voice))
        }
        requestTranslationPresentation(mayReconnect: fresh || alreadyActive)
        guard fresh, !alreadyActive else { return }
        pendingLaunchVoice = voice
        pendingLaunchStamp = sent
        pendingLaunchDeadline = Date().addingTimeInterval(30)
        resumePendingNotification()
    }

    private var pendingLaunchVoice: Bool?
    private var pendingLaunchStamp: Double = 0
    private var pendingLaunchDeadline = Date.distantPast
    func resumePendingNotification() {
        guard UIApplication.shared.applicationState == .active,
              pendingLaunchVoice != nil else { return }
        pendingLaunchVoice = nil
        guard Date() < pendingLaunchDeadline, pendingLaunchStamp > lastStoppedAt,
              abs(Date().timeIntervalSince1970 - pendingLaunchStamp) < 120 else { return }
        let live = LiveTranslationSession.shared
        guard !(live.isActive && live.microphoneSource == .watch) else { return }
        // The watch retries its own request; ask once as an additional wake path.
        _ = requestStart()
    }

    private func prepareTranslation(voice: Bool, source: String = "he") -> [String: Any] {
        let live = LiveTranslationSession.shared
        if live.isActive && live.microphoneSource == .watch { return ["ready": true, "source": live.languagePair.sourceLanguage] }
        // iOS may wake the receiver in the background without permitting
        // a long-running transcription session. Request foreground if needed.
        guard UIApplication.shared.applicationState == .active else {
            if lastLaunchNotice.map({ Date().timeIntervalSince($0) > 45 }) ?? true {
                lastLaunchNotice = Date()
                let content = UNMutableNotificationContent()
                content.title = "Sarah • Translate Live"
                content.body = "Ta montre attend l’iPhone. Touche cette notification pour reprendre la traduction hébreu → français."
                content.sound = .default
                if #available(iOS 15.0, *) { content.interruptionLevel = .timeSensitive }
                content.userInfo = ["watchTranslation": true, "voice": voice, "requestedAt": Date().timeIntervalSince1970]
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "watch-translation-start", content: content, trigger: nil),
                    withCompletionHandler: { [weak self] error in
                        if error != nil { DispatchQueue.main.async { self?.lastLaunchNotice = nil } }
                    })
            }
            return ["ready": false, "text": "Ouvre la notification sur l’iPhone. Autorise les notifications urgentes dans Réglages si nécessaire."]
        }
        if live.isActive && live.microphoneSource != .watch {
            live.stop(notifyWatch: false)
        }
        let selected = source == "fr" ? "fr" : "he"
        live.resetForNewSession()
        live.setLanguages(LiveLanguagePair(sourceLanguage: selected, targetLanguage: selected == "fr" ? "he" : "fr", isVoiceEnabled: voice))
        live.startFromWatch()
        guard live.isActive && live.microphoneSource == .watch else {
            return ["ready": false, "text": "Moteur indisponible. Réessaie."]
        }
        lastLaunchNotice = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["watch-translation-start"])
        requestTranslationPresentation()
        return ["ready": true, "source": live.languagePair.sourceLanguage]
    }
}
