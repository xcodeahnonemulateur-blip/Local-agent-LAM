"""Static invariants for Watch Translate Live. This does not run AVFAudio or WatchConnectivity."""
from pathlib import Path
import plistlib
import unittest


ROOT = Path(__file__).resolve().parents[2]
WATCH = ROOT / "SarahIA" / "SarahiaWatch"


def segment(text, start, end):
    return text.split(start, 1)[1].split(end, 1)[0]


class WatchTranslationSource(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = (WATCH / "SarahiaWatchApp.swift").read_text(encoding="utf-8").replace("\r\n", "\n")

    def test_watch_has_background_audio_mode(self):
        with (WATCH / "Info.plist").open("rb") as file:
            manifest = plistlib.load(file)
        self.assertIn("audio", manifest["UIBackgroundModes"])

    def test_first_microphone_activation_requires_foreground_and_uses_watch_route(self):
        self.assertIn("guard self.sceneIsActive else", self.source)
        activation = segment(self.source, "    private func startAudioCapture(", "    private func installAndStartAudioEngine(")
        self.assertIn("hasStartedCapture || sceneIsActive", activation)
        self.assertIn('mode == "translate" ? .record : .playAndRecord', activation)
        self.assertIn("session.activate(options: [])", activation)
        self.assertNotIn("setActive(true)", activation)

    def test_wrist_down_does_not_stop_healthy_capture(self):
        scene = segment(self.source, "    func sceneChanged(", "    func session(")
        dark = scene.split("guard phase == .active else", 1)[0]
        self.assertIn("let wasActive = sceneIsActive", dark)
        self.assertIn("sceneIsActive = phase == .active", dark)
        self.assertIn('if wasActive, !sceneIsActive, isRecording, mode == "translate"', dark)
        self.assertIn("checkTranslationLink()", dark)
        self.assertNotIn("recoverCaptureIfNeeded", dark)
        self.assertNotIn("stop()", dark)

    def test_phone_wait_never_stops_existing_watch_recording(self):
        watchdog = segment(self.source, "    private func startWatchdog()", "    func start(mode:")
        self.assertNotIn("self.stop(", watchdog)
        resume = segment(self.source, "    private func requestPhoneResumeIfNeeded()", "    func stop(")
        self.assertIn("phoneHasAcceptedStart || Date() >= startDeadline", resume)

    def test_wrist_lowered_during_activation_does_not_cancel_granted_session(self):
        activation = segment(self.source, "    private func startAudioCapture(", "    private func installAndStartAudioEngine(")
        self.assertIn("guard hasStartedCapture || sceneIsActive", activation)
        completion = activation.split("session.activate(options: [])", 1)[1]
        self.assertIn("guard self.startEpoch == epoch", completion)
        self.assertNotIn("guard self.hasStartedCapture || self.sceneIsActive", completion)
        self.assertIn("self.installAndStartAudioEngine(mode: mode)", completion)

    def test_start_payload_separates_stable_identity_from_retry_time(self):
        payload = segment(self.source, "    private var translationStartPayload", "    private func requestOpenNotice(")
        self.assertIn('"sessionStartedAt": sessionStartedAt.timeIntervalSince1970', payload)
        self.assertIn('"requestedAt": Date().timeIntervalSince1970', payload)
        bridge = (ROOT / "SarahIA" / "SarahIA" / "Services" / "SarahWatchBridge.swift").read_text()
        self.assertIn('let sessionAt = (message["sessionStartedAt"] as? Double)', bridge)
        self.assertIn('let sessionAt = (userInfo["sessionStartedAt"] as? Double)', bridge)
        busy = segment(bridge, "if isResume && live.isActive {", "guard UIApplication")
        self.assertNotIn('"terminal"', busy)

    def test_system_interruption_gates_activation_recovery(self):
        interrupt = segment(self.source, "    private func observeAudioInterruptions()", "    private func scheduleCaptureRecovery(")
        self.assertIn("self.audioInterrupted = true", interrupt)
        self.assertIn("contains(.shouldResume)", interrupt)
        self.assertIn("guard resumePromptly else", interrupt)
        self.assertIn(".appWasSuspended", interrupt)
        recovery = segment(self.source, "    private func recoverCaptureIfNeeded(", "    private func startWatchdog(")
        self.assertIn("!audioInterrupted", recovery)
        self.assertIn("!sessionActivationInFlight", recovery)

    def test_explicit_stop_invalidates_every_audio_owner(self):
        stop = segment(self.source, "    func stop(notifyPhone:", "    func togglePhoneVoice()")
        for marker in ("startEpoch &+= 1", "lastExplicitStopAt", "queuedAudioStart = nil",
                       "captureID = nil", "backlog.removeAll()", "packetSessionID = UUID()",
                       "outstandingBatch = nil", "phoneReceiverReady = false", '"sessionStartedAt"'):
            self.assertIn(marker, stop)
        self.assertIn("self.startEpoch == epoch", self.source)
        self.assertIn("self.packetSessionID == packetSession", self.source)
        self.assertIn("sent > self.lastExplicitStopAt", self.source)

    def test_ack_and_microphone_are_distinct_signals(self):
        self.assertIn("self.isMicCapturing = true", self.source)
        self.assertIn("if status == 1", self.source)
        self.assertIn("Audio reçu par l’iPhone", self.source)
        self.assertNotIn('"Traduction en direct"', self.source)

    def test_backlog_is_ordered_bounded_and_in_memory(self):
        window = segment(self.source, "    private func enqueue(", "    private func reportPhoneAudio(")
        self.assertIn("maxBufferedSeconds", window)
        self.assertIn("maxBacklogPackets", window)
        self.assertIn("outstandingBatch == nil", window)
        self.assertIn("packet.append(contentsOf: chunk.data.dropFirst(4))", window)
        self.assertIn("self.backlog.insert(contentsOf: chunks, at: 0)", window)
        self.assertIn("<= 65_536", window)
        for marker in ("FileManager", "transferFile", "URLSession"):
            self.assertNotIn(marker, window)

    def test_resume_distinguishes_explicit_stop_and_legacy_receiver(self):
        resume = segment(self.source, "    private func requestPhoneResumeIfNeeded()", "    func stop(")
        for marker in ('"watch.resume"', '"sessionStartedAt"', '"requestedAt"', '"sourceLanguage"',
                       '"targetLanguage"', 'reply["terminal"]', 'reply["ready"] == nil'):
            self.assertIn(marker, resume)
        ready = segment(self.source, "    private func attemptPendingStart()", "    private var translationStartPayload")
        self.assertIn("requestCapturePermission(mode:", ready)
        self.assertNotIn('reply["ready"]', ready)
        self.assertIn('reply["localNoticeRequested"]', resume)

    def test_native_notification_queue_does_not_wait_for_opt_in_relay(self):
        notice = segment(self.source, "    private func requestOpenNotice(", "    private func scheduleStartRetry(")
        self.assertLess(notice.index("transferUserInfo(payload)"), notice.index("SarahWatchPushRelay.requestStart"))
        self.assertIn("!queuedStartNotice", notice)
        self.assertIn("isCompanionAppInstalled", self.source)

    def test_transcript_from_watch_initiated_ack_preserves_legacy_byte(self):
        receipt = segment(self.source, "    private func finishAudioBatch(", "    private func requestPhoneResumeIfNeeded()")
        self.assertIn("let status = reply?.first", receipt)
        self.assertIn("Data(reply.dropFirst())", receipt)
        self.assertIn("applyPhoneTranscript(transcript)", receipt)
        self.assertIn("updatedAt > max(lastTranscriptAt, languageChangeFloor)", self.source)


if __name__ == "__main__":
    unittest.main()
