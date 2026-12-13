#!/usr/bin/env python3
"""Pair real CoreSimulator runtimes, install both unsigned apps, exercise WatchConnectivity."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
REPORT = Path(os.environ.get("LAM_SIM_ARTIFACTS", "paired-sim-results")).resolve()
WATCH = ROOT / "SarahIA/SarahiaWatch/SarahiaWatchApp.swift"
PHONE = ROOT / "SarahIA/SarahIA/Services/SarahWatchBridge.swift"
REPORT.mkdir(parents=True, exist_ok=True)
LOG = REPORT / "simctl.txt"
OUT = REPORT / "result.md"

WRITER = '''
#if DEBUG && targetEnvironment(simulator)
private func lamPairQAMark(_ name: String) {
    guard UserDefaults.standard.bool(forKey: "lamPairedQA") else { return }
    let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? Data("observed\\n".utf8).write(to: dir.appendingPathComponent("lam-pair-\\(name)"), options: .atomic)
}
private func lamPairQASnapshot(_ name: String, _ fields: [String: Any]) {
    guard UserDefaults.standard.bool(forKey: "lamPairedQA"),
          let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return }
    let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? data.write(to: dir.appendingPathComponent("lam-pair-\\(name)-snapshot.json"), options: .atomic)
}
#endif
'''


def patch_one(path, changes, append=""):
    text = path.read_text()
    for old, new in changes:
        assert text.count(old) == 1, f"QA hook no longer matches {path.name}: {old[:80]}"
        text = text.replace(old, new)
    path.write_text(text + append)


def patch():
    patch_one(WATCH, [
        ("            WatchHomeView()\n                .environmentObject(link)", '''            Group {
                #if DEBUG && targetEnvironment(simulator)
                if UserDefaults.standard.bool(forKey: "lamPairedQA") {
                    WatchListeningView(mode: .translate)
                        .task { await link.lamPairQAControl() }
                } else {
                    WatchHomeView()
                }
                #else
                WatchHomeView()
                #endif
            }
                .environmentObject(link)'''),
        ("    func sceneChanged(_ phase: ScenePhase) {", '''    #if DEBUG && targetEnvironment(simulator)
    @MainActor
    func lamPairQAControl() async {
        lamPairQAMark("watch-view")
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        while !Task.isCancelled {
            let wc = WCSession.default
            lamPairQASnapshot("watch", [
                "active": sceneIsActive,
                "activation": wc.activationState.rawValue,
                "companionAppInstalled": wc.isCompanionAppInstalled,
                "reachable": wc.isReachable,
                "recordPermission": AVAudioSession.sharedInstance().recordPermission.rawValue,
                "recordPermissionGranted": AVAudioSession.sharedInstance().recordPermission == .granted,
                "isStarting": isStarting,
                "waiting": isWaitingForStart,
                "recording": isRecording,
                "capturing": isMicCapturing,
                "audioInterrupted": audioInterrupted,
                "engineRunning": audioEngine.isRunning,
                "audioAcceptedByPhone": isPhoneReceiving,
                "status": message
            ])
            if sceneIsActive { lamPairQAMark("watch-active") }
            if WCSession.default.activationState == .activated {
                lamPairQAMark("watch-wc-activated")
                if WCSession.default.isCompanionAppInstalled { lamPairQAMark("watch-companion-installed") }
                if WCSession.default.isReachable { lamPairQAMark("watch-phone-reachable") }
            }
            if isMicCapturing { lamPairQAMark("watch-mic-buffer") }
            if isPhoneReceiving { lamPairQAMark("watch-audio-ack") }
            for command in ["start", "stop", "wrist-down", "wrist-up", "audio-began", "audio-ended", "audio-suspended"] {
                let signal = dir.appendingPathComponent("lam-pair-command-\\(command)")
                if FileManager.default.fileExists(atPath: signal.path) {
                    try? FileManager.default.removeItem(at: signal)
                    switch command {
                    case "start": start(mode: "translate")
                    case "stop": stop()
                    case "wrist-down": sceneChanged(.background)
                    case "wrist-up": sceneChanged(.active)
                    case "audio-began", "audio-ended", "audio-suspended":
                        let phase: AVAudioSession.InterruptionType = command == "audio-ended" ? .ended : .began
                        var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: phase.rawValue]
                        if command == "audio-ended" {
                            info[AVAudioSessionInterruptionOptionKey] = AVAudioSession.InterruptionOptions.shouldResume.rawValue
                        }
                        if command == "audio-suspended" { info[AVAudioSessionInterruptionWasSuspendedKey] = true }
                        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
                            object: AVAudioSession.sharedInstance(), userInfo: info)
                    default: break
                    }
                    lamPairQAMark("watch-command-\\(command)-ran")
                }
            }
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
        }
    }
    #endif

    func sceneChanged(_ phase: ScenePhase) {'''),
        ("        resumeProbeSentAt = now\n        WCSession.default.sendMessage(payload, replyHandler:", '''        resumeProbeSentAt = now
        #if DEBUG && targetEnvironment(simulator)
        lamPairQAMark("watch-interactive-start-send")
        #endif
        WCSession.default.sendMessage(payload, replyHandler:'''),
        ("                self.resumeProbeID = nil\n                self.requestOpenNotice(payload: payload, allowRelay: true)", '''                self.resumeProbeID = nil
                #if DEBUG && targetEnvironment(simulator)
                lamPairQAMark("watch-interactive-start-error")
                #endif
                self.requestOpenNotice(payload: payload, allowRelay: true)'''),
        ('                session.transferUserInfo(stopMessage)\n                if session.isReachable {', """                session.transferUserInfo(stopMessage)
                #if DEBUG && targetEnvironment(simulator)
                lamPairQAMark("watch-translate-stop-queued")
                #endif
                if session.isReachable {"""),
    ], WRITER)
    # Instrument the genuine failure path only in the unsigned simulator app.
    watch_source = WATCH.read_text()
    old = "    private func captureStartFailed(mode: String, error: Error) {"
    assert watch_source.count(old) == 1
    watch_source = watch_source.replace(old, old + """
        #if DEBUG && targetEnvironment(simulator)
        let failure = error as NSError
        let format = stage == "format-or-engine" ? audioEngine.inputNode.outputFormat(forBus: 0) : nil
        lamPairQASnapshot("watch-capture-error", [
            "stage": stage, "domain": failure.domain, "code": failure.code,
            "sampleRate": format?.sampleRate ?? 0, "channels": Int(format?.channelCount ?? 0),
            "hasStartedCapture": hasStartedCapture, "active": sceneIsActive
        ])
        #endif
""").replace("mode: String, error: Error) {", "mode: String, error: Error, stage: String) {", 1)
    failure = "captureStartFailed(mode: mode, error: error)"
    assert watch_source.count(failure) == 2
    before, mid, after = watch_source.split(failure)
    watch_source = (before + 'captureStartFailed(mode: mode, error: error, stage: "category")' + mid
                    + 'captureStartFailed(mode: mode, error: error, stage: "format-or-engine")' + after)
    old = "self.captureStartFailed(mode: mode, error: failure)"
    assert watch_source.count(old) == 1
    WATCH.write_text(watch_source.replace(old, 'self.captureStartFailed(mode: mode, error: failure, stage: "activation")'))
    app = ROOT / "SarahIA/SarahIA/SarahIAApp.swift"
    old = "        NotificationService.shared.clearBadge()\n        let info = response.notification.request.content.userInfo"
    patch_one(app, [(old, old + """
        #if DEBUG && targetEnvironment(simulator)
        if info["watchTranslation"] as? Bool == true,
           response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            lamPairQAMark("phone-real-notice-tap")
        }
        #endif""")], WRITER)
    patch_one(PHONE, [
        ("            name: UIApplication.didBecomeActiveNotification, object: nil)\n    }", '''            name: UIApplication.didBecomeActiveNotification, object: nil)
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "lamPairedQA") {
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                  object: nil, queue: .main) { _ in
                lamPairQAMark("phone-entered-background")
            }
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                let wc = WCSession.default
                let state = UIApplication.shared.applicationState
                let live = LiveTranslationSession.shared
                let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
                let signal = dir.appendingPathComponent("lam-pair-command-local-start")
                if state == .active, FileManager.default.fileExists(atPath: signal.path) {
                    try? FileManager.default.removeItem(at: signal)
                    let now = Date().timeIntervalSince1970
                    let payload: [String: Any] = ["type": "watch.start", "mode": "translate",
                        "requestedAt": now, "sessionStartedAt": now, "voice": false]
                    self.session(wc, didReceiveMessage: payload) { _ in
                        if live.isActive && live.microphoneSource == .watch { lamPairQAMark("phone-local-start") }
                    }
                    UserDefaults.standard.set(now, forKey: "lamPairLocalQATimestamp")
                }
                let stopSignal = dir.appendingPathComponent("lam-pair-command-local-stop")
                if state == .active, FileManager.default.fileExists(atPath: stopSignal.path) {
                    try? FileManager.default.removeItem(at: stopSignal)
                    self.session(wc, didReceiveMessage: ["type": "watch.stop", "stoppedAt": Date().timeIntervalSince1970])
                    DispatchQueue.main.async {
                        if !live.isActive { lamPairQAMark("phone-local-stop") }
                    }
                }
                let noticeTapSignal = dir.appendingPathComponent("lam-pair-command-local-notice-tap")
                if state == .active, FileManager.default.fileExists(atPath: noticeTapSignal.path) {
                    try? FileManager.default.removeItem(at: noticeTapSignal)
                    let now = Date().timeIntervalSince1970
                    self.resumeTranslationFromNotification(["watchTranslation": true, "requestedAt": now,
                                                            "sessionStartedAt": now])
                    if !live.isActive { lamPairQAMark("phone-local-notice-tap-no-mic") }
                }
                let staleSignal = dir.appendingPathComponent("lam-pair-command-local-stale")
                if state == .active, FileManager.default.fileExists(atPath: staleSignal.path) {
                    try? FileManager.default.removeItem(at: staleSignal)
                    let now = Date().timeIntervalSince1970
                    let oldSession = UserDefaults.standard.double(forKey: "lamPairLocalQATimestamp")
                    self.session(wc, didReceiveMessage: ["type": "watch.resume", "mode": "translate",
                        "requestedAt": now, "sessionStartedAt": oldSession]) { reply in
                        if reply["terminal"] as? Bool == true && !live.isActive { lamPairQAMark("phone-local-stale-rejected") }
                    }
                }
                let fields: [String: Any] = [
                    "appState": state.rawValue, "active": state == .active,
                    "activation": wc.activationState.rawValue, "paired": wc.isPaired,
                    "watchAppInstalled": wc.isWatchAppInstalled, "reachable": wc.isReachable,
                    "sessionActive": live.isActive, "watchIsSource": live.microphoneSource == .watch
                ]
                UNUserNotificationCenter.current().getNotificationSettings { settings in
                    var snapshot = fields
                    snapshot["notificationsAuthorized"] = settings.authorizationStatus == .authorized
                    snapshot["notificationStatus"] = settings.authorizationStatus.rawValue
                    lamPairQASnapshot("phone", snapshot)
                }
                withExtendedLifetime(self) {}
            }
        }
        #endif
    }'''),
        ("        updateStatus(session)\n        DispatchQueue.main.async { SarahPushRelayClient.shared.syncWatchCredentials() }", '''        updateStatus(session)
        #if DEBUG && targetEnvironment(simulator)
        if state == .activated && session.isPaired { lamPairQAMark("phone-wc-paired") }
        #endif
        DispatchQueue.main.async { SarahPushRelayClient.shared.syncWatchCredentials() }'''),
        ("        let live = LiveTranslationSession.shared\n        guard isFreshRequest(requestedAt), sessionAt.isFinite, sessionAt > 0,", '''        let live = LiveTranslationSession.shared
        #if DEBUG && targetEnvironment(simulator)
        lamPairQAMark("phone-received-start")
        #endif
        guard isFreshRequest(requestedAt), sessionAt.isFinite, sessionAt > 0,'''),
        ("        NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)\n        return readinessReply(live)", '''        NotificationCenter.default.post(name: .sarahPresentLiveTranslation, object: nil)
        #if DEBUG && targetEnvironment(simulator)
        lamPairQAMark("phone-started-watch-source")
        if LiveSpeechTranslationPipeline.shared.isRecognitionReady { lamPairQAMark("phone-recognizer-ready") }
        #endif
        return readinessReply(live)'''),
        ("            if live.isActive && live.microphoneSource == .watch { live.stop(notifyWatch: false) }",'''            if live.isActive && live.microphoneSource == .watch {
                live.stop(notifyWatch: false)
                #if DEBUG && targetEnvironment(simulator)
                if !live.isActive { lamPairQAMark("phone-stopped-watch-source") }
                #endif
            }'''),
        ("                            self.launchNoticeSessionAt = sessionAt",'''                            self.launchNoticeSessionAt = sessionAt
                            #if DEBUG && targetEnvironment(simulator)
                            lamPairQAMark("phone-background-notice-enqueued")
                            let qaNoticeID = self.watchLaunchNoticeID
                            if UserDefaults.standard.bool(forKey: "lamPairedQA") {
                                for delay in [0.2, 1.0, 3.0, 8.0] {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                                        center.getDeliveredNotifications { notices in
                                            if notices.contains(where: { $0.request.identifier == qaNoticeID }) {
                                                lamPairQAMark("phone-notice-delivered-inventory")
                                            }
                                        }
                                    }
                                }
                            }
                            #endif'''),
    ], WRITER)
    patch_one(WATCH, [
        ('            queuedStartTransfer = WCSession.default.transferUserInfo(payload)', """            queuedStartTransfer = WCSession.default.transferUserInfo(payload)
        #if DEBUG && targetEnvironment(simulator)
            lamPairQAMark("watch-locked-userinfo-queued")
        #endif"""),
        ('                self.updateLanguages(from: reply)', """                self.updateLanguages(from: reply)
        #if DEBUG && targetEnvironment(simulator)
                lamPairQASnapshot("watch-start-reply", [
                    "ready": reply["ready"] as? Bool ?? false,
                    "needsForeground": reply["needsForeground"] as? Bool ?? false,
                    "localNoticeRequested": reply["localNoticeRequested"] as? Bool ?? false
                ])
        #endif"""),
        ('    func session(_ session: WCSession, didReceiveApplicationContext', """    #if DEBUG && targetEnvironment(simulator)
    func session(_ session: WCSession, didFinish transfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let type = transfer.userInfo["type"] as? String,
              type == "watch.start" || type == "watch.resume" else { return }
        let failure = error.map { $0 as NSError }
        lamPairQASnapshot("watch-start-transfer-finished", [
            "ok": failure == nil, "domain": failure?.domain ?? "", "code": failure?.code ?? 0
        ])
    }
    #endif

    func session(_ session: WCSession, didReceiveApplicationContext"""),
    ])
    patch_one(PHONE, [
        ('            // Queued transfers may arrive on a later launch.', """            #if DEBUG && targetEnvironment(simulator)
            lamPairQAMark("phone-locked-userinfo-received")
            #endif
            // Queued transfers may arrive on a later launch."""),
        ('                self.scheduleLocalLaunchNotice(voice: userInfo', """                #if DEBUG && targetEnvironment(simulator)
                lamPairQAMark("phone-locked-userinfo-passed-filters")
                #endif
                self.scheduleLocalLaunchNotice(voice: userInfo"""),
        ('        noticeInFlightForSessionAt = sessionAt\n        let center', """        noticeInFlightForSessionAt = sessionAt
        #if DEBUG && targetEnvironment(simulator)
        lamPairQAMark("phone-locked-notice-settings")
        #endif
        let center"""),
        ('                        if error == nil {\n                            self.launchNoticeSessionAt', """                        #if DEBUG && targetEnvironment(simulator)
                        let failure = error.map { $0 as NSError }
                        lamPairQASnapshot("phone-locked-notice-add", [
                            "ok": failure == nil, "domain": failure?.domain ?? "", "code": failure?.code ?? 0
                        ])
                        #endif
                        if error == nil {
                            self.launchNoticeSessionAt"""),
    ])
    # Recognition model weights intentionally not downloaded; start/stop/transport can be tested independently.


def sim(*args, timeout=100, check=True):
    try:
        p = subprocess.run(["xcrun", "simctl", *map(str, args)], check=False,
                           capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired as e:
        with LOG.open("a") as out:
            out.write(f"\n{args!r}: timeout {timeout}s\n")
        if check:
            raise RuntimeError(f"simctl timed out: {args[:2]}") from e
        return subprocess.CompletedProcess(args, 124, "", "timeout")
    with LOG.open("a") as out:
        out.write(f"\n{args!r} rc={p.returncode}\n{p.stdout}{p.stderr}")
    if check and p.returncode:
        raise RuntimeError(f"simctl failed: {args[:2]}")
    return p


def bundle(path):
    return plistlib.loads((path / "Info.plist").read_bytes())["CFBundleIdentifier"]


def versions():
    listing = json.loads(sim("list", "-j").stdout)
    r = [x for x in listing["runtimes"] if x.get("isAvailable")]
    nums = lambda x: tuple(int(n) for n in x["version"].split("."))
    ios = sorted((x for x in r if ".iOS-" in x["identifier"]),
                 key=lambda x: (not x["version"].startswith("18."), nums(x)))
    watch = sorted((x for x in r if ".watchOS-" in x["identifier"]), key=nums)
    types = {x["name"]: x for x in listing["devicetypes"]}
    phones = ["iPhone 14", "iPhone 15", "iPhone 16", "iPhone 17", "iPhone 17 Pro"]
    watches = sorted((x for x in types if x.startswith("Apple Watch") and "(" in x),
                     key=lambda x: (not x.startswith("Apple Watch SE"), x))
    for p_os in ios:
        phone_major = nums(p_os)[0]
        matching = [x for x in watch if nums(x)[0] == phone_major or
                    (phone_major < 20 and nums(x)[0] == phone_major - 7)]
        for p in phones:
            if p not in types:
                continue
            for w_os in matching:
                for w in watches:
                    p_type, w_type = types[p], types[w]
                    if p_type.get("minRuntimeVersion", 0) > packed(nums(p_os)):
                        continue
                    if w_type.get("minRuntimeVersion", 0) > packed(nums(w_os)):
                        continue
                    yield p, p_os, p_type, w, w_os, w_type


def packed(parts):
    nums = (*parts, 0, 0)[:3]
    return (nums[0] << 16) | (nums[1] << 8) | nums[2]


def get_id(s):
    return next(iter(re.findall(r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", s)), None)


def paired(phone, watch):
    data = json.loads(sim("list", "pairs", "-j").stdout)["pairs"]
    return next(((key, value) for key, value in data.items()
                 if value.get("watch", {}).get("udid") == watch and
                    (value.get("phone") or value.get("companion") or {}).get("udid") == phone), None)


def select_pair():
    sim("help", "pair", check=False)
    sim("help", "pair_activate", check=False)
    for count, (pn, pr, pt, wn, wr, wt) in enumerate(versions()):
        if count >= 30:
            break
        p = sim("create", "LAM QA " + pn, pt["identifier"], pr["identifier"], check=False)
        phone = get_id(p.stdout) if p.returncode == 0 else None
        if not phone:
            continue
        w = sim("create", "LAM QA " + wn, wt["identifier"], wr["identifier"], check=False)
        watch = get_id(w.stdout) if w.returncode == 0 else None
        if not watch:
            sim("delete", phone, check=False)
            continue
        outcome = sim("pair", watch, phone, check=False, timeout=45)
        pair = paired(phone, watch)
        if outcome.returncode != 0 and not pair:
            sim("delete", watch, check=False)
            sim("delete", phone, check=False)
            continue
        if not pair:
            raise RuntimeError("simctl pair returned success but the pair was absent from inventory")
        sim("pair_activate", pair[0], check=False, timeout=30)
        return phone, watch, f'{pn} iOS {pr["version"]} / {wn} watchOS {wr["version"]}'
    raise RuntimeError("No compatible iPhone/Apple Watch simulator pair could be created")


def marker(path, name):
    return (path / ("lam-pair-" + name)).is_file()


def wait_for(path, name, timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if marker(path, name):
            return True
        time.sleep(0.5)
    return False


def command(path, name):
    (path / ("lam-pair-command-" + name)).touch()


def data_dir(device, identifier):
    return Path(sim("get_app_container", device, identifier, "data").stdout.strip()) / "Documents"


def snapshot(path, identifier, label):
    source = path / ("lam-pair-" + identifier + "-snapshot.json")
    try:
        values = json.loads(source.read_text())
    except (OSError, ValueError):
        return None
    (REPORT / f"{identifier}-{label}.json").write_text(json.dumps(values, indent=2) + "\n")
    return values


def run_maestro(phone, name):
    flow = ROOT / ".maestro/qa1236" / (name + ".yaml")
    folder = REPORT / name
    folder.mkdir(exist_ok=True)
    env = dict(os.environ, MAESTRO_DRIVER_STARTUP_TIMEOUT="240000")
    with (folder / "maestro.log").open("w") as log:
        outcome = subprocess.run(["maestro", "--device", phone, "test",
                                  "--test-output-dir", str(folder), "--debug-output", str(folder), str(flow)],
                                 cwd=folder, stdout=log, stderr=subprocess.STDOUT, env=env, timeout=360)
    return outcome.returncode == 0


def test():
    lines = ["# Audit des simulateurs iPhone ↔ Apple Watch", "",
             "Aucun compte Apple ni dépôt TestFlight. Pas de modèle téléchargé, de voix réelle ni de montre physique."]
    phone = watch = p_dir = w_dir = None
    status = 1
    try:
        phone, watch, desc = select_pair()
        lines.append(f"- Appareils réellement jumelés par CoreSimulator : {desc}.")
        OUT.write_text("\n".join(lines) + "\n")
        # Concurrent first-boot migrations previously blocked both pair inventory and
        # phone UI commands after bootstatus. Prove each phone is responsive before
        # booting the already-paired Watch; pair metadata was checked by select_pair.
        for device, label in ((phone, "iPhone"), (watch, "Watch")):
            sim("boot", device, check=False)
            sim("bootstatus", device, "-b", timeout=480)
            for attempt in range(3):
                probe = sim("listapps", device, check=False, timeout=50)
                if probe.returncode == 0:
                    lines.append(f"- {label} prêt après démarrage : inventaire embarqué accessible (essai {attempt + 1}).")
                    break
                time.sleep(8)
            else:
                raise RuntimeError(f"{label} CoreSimulator is not responding after boot; no app or notification result")
        lines.append("- Inventaire de la paire vérifié avant démarrage ; état WatchConnectivity mesuré dans chaque app.")
        if not Path(os.environ["APP_PATH"]).is_dir() or not Path(os.environ["WATCH_APP_PATH"]).is_dir():
            raise RuntimeError("App non compilée")
        phone_app, watch_app = map(Path, (os.environ["APP_PATH"], os.environ["WATCH_APP_PATH"]))
        phone_bundle, watch_bundle = map(bundle, (phone_app, watch_app))
        assert plistlib.loads((watch_app / "Info.plist").read_bytes())["WKCompanionAppBundleIdentifier"] == phone_bundle
        sim("install", phone, phone_app, timeout=120)
        sim("install", watch, watch_app, timeout=120)
        lines.append("- Les deux applications ont été installées.")
        sim("listapps", phone, check=False, timeout=30)
        sim("listapps", watch, check=False, timeout=30)
        sim("privacy", watch, "grant", "microphone", watch_bundle, check=False)
        sim("launch", phone, phone_bundle, "-lamPairedQA", "YES")
        sim("io", phone, "screenshot", REPORT / "iphone-before-onboarding.png", check=False)
        phone_home = run_maestro(phone, "paired-iphone-onboarding")
        p_dir = data_dir(phone, phone_bundle)
        wait_for(p_dir, "phone-snapshot.json", 10)
        phone_pre = snapshot(p_dir, "phone", "before-watch") or {}
        lines.append(f"- iPhone après autorisation et fermeture de l’installateur : {'accueil vérifié' if phone_home else 'accueil non confirmé, consulter la trace Maestro'}.")
        lines.append(f"- Autorisation de notifications iOS : {phone_pre.get('notificationsAuthorized', 'non confirmée')}.")
        sim("io", phone, "screenshot", REPORT / "iphone-after-onboarding.png", check=False)
        OUT.write_text("\n".join(lines) + "\n")
        if not phone_home:
            raise RuntimeError("Écran d’accueil iPhone non confirmé après le prérequis")
        sim("launch", watch, watch_bundle, "-lamPairedQA", "YES")
        lines.append("- Exécutables iPhone et Watch réellement lancés.")
        w_dir = data_dir(watch, watch_bundle)
        watch_open = wait_for(w_dir, "watch-view", 35)
        lines.append(f"- Écran Translate Live de la montre exécuté : {'oui' if watch_open else 'non confirmé'}.")
        sim("io", phone, "screenshot", REPORT / "iphone-launch.png", check=False)
        sim("io", watch, "screenshot", REPORT / "watch-translate-live.png", check=False)
        OUT.write_text("\n".join(lines) + "\n")
        if not watch_open:
            raise RuntimeError("Watch SwiftUI hook did not start")
        reachable = wait_for(w_dir, "watch-phone-reachable", 45)
        lines.append(f"- Portée WatchConnectivity observée par la Watch : {'oui' if reachable else 'non confirmée'}.")
        watch_pre = snapshot(w_dir, "watch", "before-start") or {}
        lines.append(f"- Micro Watch Simulator autorisé par le système : {watch_pre.get('recordPermissionGranted', 'non confirmé')}.")
        command(w_dir, "start")
        watch_started = wait_for(w_dir, "watch-command-start-ran", 15)
        assert watch_started, "Watch start command not executed"
        phone_started = wait_for(p_dir, "phone-started-watch-source", 55)
        phone_observed = marker(p_dir, "phone-received-start")
        phone_live = snapshot(p_dir, "phone", "after-watch-start") or {}
        watch_live = snapshot(w_dir, "watch", "after-start") or {}
        capture_error = snapshot(w_dir, "watch-capture-error", "after-start")
        if capture_error:
            lines.append("- Échec d’activation/capture (étape et code) : " + json.dumps(capture_error, sort_keys=True))

        lines.append(f"- Watch après LIVE : {watch_live.get('status', 'état non observé')!s}; WCSession active={watch_live.get('activation', '?')}, app iPhone installée={watch_live.get('companionAppInstalled', '?')}, joignable={watch_live.get('reachable', '?')}.")
        lines.append(f"- iPhone pendant LIVE : premier plan={phone_live.get('active', '?')}, WCSession active={phone_live.get('activation', '?')}, jumelé={phone_live.get('paired', '?')}, app Watch installée={phone_live.get('watchAppInstalled', '?')}.")
        lines.append(f"- Vrai message WatchConnectivity Watch → iPhone reçu : {'oui' if phone_observed else 'non confirmé'}.")
        lines.append(f"- Session iPhone source Watch démarrée dans le code de production : {'oui' if phone_started else 'non confirmé'}.")
        phone_screen = False
        if phone_started:
            sim("io", phone, "screenshot", REPORT / "iphone-after-watch-start.png", check=False)
            phone_screen = run_maestro(phone, "paired-iphone-translate")
        lines.append(f"- Écran iPhone Translate Live effectivement affiché : {'oui' if phone_screen else 'non confirmé'}.")
        lines.append(f"- Buffer micro du simulateur produit : {'oui' if marker(w_dir, 'watch-mic-buffer') else 'non confirmé'}.")
        lines.append(f"- Accusé audio iPhone : {'oui' if marker(w_dir, 'watch-audio-ack') else 'non confirmé (modèle de reconnaissance non provisionné)'}.")
        if watch_live.get("recording") is True:
            # Exercise the real handlers, not a sensor simulation. An active recording
            # is required before transitions count; no fake PCM is injected here.
            for event in ("wrist-down", "wrist-up", "audio-began", "audio-ended", "audio-suspended"):
                command(w_dir, event)
                handled = wait_for(w_dir, "watch-command-" + event + "-ran", 12)
                time.sleep(2)
                state = snapshot(w_dir, "watch", "lifecycle-" + event) or {}
                lines.append(f"- Handler simulé {event}: exécuté={handled}, session={state.get('recording')}, capture={state.get('capturing')}, moteur={state.get('engineRunning')}, interrompu={state.get('audioInterrupted')}.")
        else:
            lines.append("- Cycle de capture non exercé : aucune session d’enregistrement Watch active, ne pas déduire une reprise.")
        (p_dir / "lam-pair-phone-stopped-watch-source").unlink(missing_ok=True)
        command(w_dir, "stop")
        stopped = wait_for(p_dir, "phone-stopped-watch-source", 30) if phone_started else False
        lines.append(f"- Stop depuis la montre ferme la session iPhone : {'oui' if stopped else 'non confirmé'}.")
        lines.append("- Reconnexion après perte de transport : non vérifiée dans ce scénario.")
        watch_stop_processed = wait_for(w_dir, "watch-command-stop-ran", 15)
        time.sleep(2)
        watch_state = snapshot(w_dir, "watch", "local-stop") or {}
        watch_local_stop = watch_stop_processed and all(watch_state.get(k) is False for k in ("isStarting", "waiting", "recording", "capturing"))
        lines.append(f"- Contrôle local Watch Stop : {'arrêt vérifié' if watch_local_stop else 'non confirmé'}.")
        lines.append(f"- Arrêt Translate Live réellement mis en file WatchConnectivity : {marker(w_dir, 'watch-translate-stop-queued')}.")
        if not phone_started and not phone_observed:
            lines.append("- Diagnostic local iPhone, messages synthétiques injectés au délégué, PAS de transport Apple :")
            command(p_dir, "local-start")
            local_start = wait_for(p_dir, "phone-local-start", 25)
            local_ui = run_maestro(phone, "paired-iphone-translate") if local_start else False
            command(p_dir, "local-stop")
            local_stop = wait_for(p_dir, "phone-local-stop", 20) if local_start else False
            command(p_dir, "local-stale")
            local_stale = wait_for(p_dir, "phone-local-stale-rejected", 20) if local_stop else False
            lines.append(f"  - Démarrer : {local_start}; interface : {local_ui}; Stop : {local_stop}; ancien Resume refusé : {local_stale}.")
            local_dismiss = run_maestro(phone, "paired-iphone-translate-close") if local_ui else False
            if local_dismiss and local_stop:
                command(p_dir, "local-notice-tap")
                tap_no_mic = wait_for(p_dir, "phone-local-notice-tap-no-mic", 20)
                tap_opens = run_maestro(phone, "paired-iphone-translate") if tap_no_mic else False
                lines.append(f"  - Toucher simulé de notification (pas de notification reçue) : ouvre l’écran={tap_opens}, aucun micro démarré={tap_no_mic}.")
            lines.append("  - Ces contrôles n’autorisent pas la sortie de bêta à eux seuls.")
        locked_ok = False
        lines.append(f"- Trafic Watch Start : envoi interactif={marker(w_dir, 'watch-interactive-start-send')}, erreur remontée par WCSession={marker(w_dir, 'watch-interactive-start-error')}.")
        latest_phone = snapshot(p_dir, "phone", "before-lock") or {}
        # A snapshot produced by a periodic UI timer can be stale during Maestro.
        # On the normal path the fresh Stop marker is emitted synchronously in
        # handleStop only after the actual LiveTranslationSession is inactive.
        phone_idle_confirmed = stopped if phone_started else latest_phone.get("sessionActive") is False
        lines.append(f"- Avant verrouillage : arrêt direct iPhone={stopped}; dernier échantillon de minuterie={latest_phone.get('sessionActive')}.")
        if watch_local_stop and phone_idle_confirmed:
            for marker_name in ("phone-entered-background", "phone-background-notice-enqueued", "phone-stopped-watch-source"):
                (p_dir / ("lam-pair-" + marker_name)).unlink(missing_ok=True)
            for name in ("watch-command-start-ran", "watch-interactive-start-send", "watch-interactive-start-error",
                         "watch-locked-userinfo-queued", "watch-start-reply-snapshot.json", "watch-start-transfer-finished-snapshot.json"):
                (w_dir / ("lam-pair-" + name)).unlink(missing_ok=True)
            for name in ("phone-received-start", "phone-locked-userinfo-received", "phone-locked-userinfo-passed-filters",
                         "phone-locked-notice-settings", "phone-locked-notice-add-snapshot.json"):
                (p_dir / ("lam-pair-" + name)).unlink(missing_ok=True)
            with ThreadPoolExecutor(max_workers=1) as pool:
                flow = pool.submit(run_maestro, phone, "paired-iphone-locked-notice")
                phone_background = wait_for(p_dir, "phone-entered-background", 230)
                if phone_background:
                    # Only the real Watch app sends the next command. No synthetic push.
                    command(w_dir, "start")
                locked_ok = flow.result()
            transport = {name: marker(w_dir, name) for name in (
                "watch-interactive-start-send", "watch-interactive-start-error", "watch-locked-userinfo-queued")}
            transport.update({name: marker(p_dir, name) for name in (
                "phone-received-start", "phone-locked-userinfo-received", "phone-locked-userinfo-passed-filters",
                "phone-locked-notice-settings")})
            for directory, name in ((w_dir, "watch-start-reply"),
                                    (w_dir, "watch-start-transfer-finished"), (p_dir, "phone-locked-notice-add")):
                transport[name] = snapshot(directory, name, "locked")
            lines.append("- Tracé segmenté de la deuxième demande réelle : " + json.dumps(transport, sort_keys=True))
            notice_enqueued = marker(p_dir, "phone-background-notice-enqueued")
            watch_ran = marker(w_dir, "watch-command-start-ran")
            inventory_delivered = marker(p_dir, "phone-notice-delivered-inventory")
            actual_tap = marker(p_dir, "phone-real-notice-tap")
            lines.append(f"- Notification Apple inventaire présente : {inventory_delivered} ; callback de toucher réellement observé : {actual_tap}.")

            phone_opened = run_maestro(phone, "paired-iphone-translate") if locked_ok else False
            locked_ok = phone_background and watch_ran and notice_enqueued and actual_tap and locked_ok and phone_opened
            lines.append(f"- iPhone passé en arrière-plan par verrouillage : {phone_background}; commande lancée sur la Watch : {watch_ran}.")
            lines.append(f"- Notification locale demandée par LAM sur vrai relais : {notice_enqueued}; carte verrouillée touchée et écran ouvert : {locked_ok}.")
            command(w_dir, "stop")
        else:
            lines.append("- Verrouillage et notification non exercés : la montre ou le téléphone ne sont pas revenus à une session locale inactive.")
        status = 0 if phone_started and phone_screen and stopped and locked_ok else 1
    except (RuntimeError, ValueError, OSError, AssertionError, subprocess.SubprocessError) as e:
        lines.append(f"- Audit interrompu : {type(e).__name__} : {e}.")
    finally:
        if p_dir: snapshot(p_dir, "phone", "final")
        if w_dir: snapshot(w_dir, "watch", "final")
        if phone or watch:
            for uid, slug in ((phone, "iphone-final"), (watch, "watch-final")):
                if uid:
                    sim("io", uid, "screenshot", REPORT / (slug + ".png"), check=False, timeout=20)
        OUT.write_text("\n".join(lines) + "\n")
        print(OUT.read_text())
    return status


if __name__ == "__main__":
    if sys.argv[1] == "patch":
        patch()
    else:
        sys.exit(test())
