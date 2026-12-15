"""Static regression checks for Watch Translate Live. No build or device required."""
import plistlib
from pathlib import Path
import unittest

WATCH = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahiaWatch"
SOURCE = (WATCH / "SarahiaWatchApp.swift").read_text()


def section(start, end):
    return SOURCE.split(start, 1)[1].split(end, 1)[0]


class WristAudioTests(unittest.TestCase):
    def test_wrist_down_does_not_stop_or_reconfigure_the_microphone(self):
        with (WATCH / "Info.plist").open("rb") as info:
            self.assertIn("audio", plistlib.load(info)["UIBackgroundModes"])
        inactive = section("func sceneChanged(", "guard phase == .active else")
        self.assertIn("checkTranslationLink()", inactive)
        for action in ("stop()", "setActive", "recoverCaptureIfNeeded", "startAudioCapture"):
            self.assertNotIn(action, inactive)
        self.assertIn('mode == "translate" ? .record : .playAndRecord', SOURCE)

    def test_interruption_preserves_translation_intent_and_retries(self):
        audio = section("private func observeAudioInterruptions()", "private func scheduleCaptureRecovery(")
        self.assertIn("reason == .appWasSuspended || wasSuspended", audio)
        self.assertIn("guard resumePromptly else", audio)
        self.assertIn("scheduleCaptureRecovery(after: 0.20, force: true)", audio)
        self.assertNotIn("self.stop()", audio)
        self.assertIn("self.audioEngine = AVAudioEngine()", audio)
        self.assertIn('hasStartedCapture || sceneIsActive', SOURCE)

    def test_stop_invalidates_scheduled_recovery_and_old_buffers(self):
        stop = section("func stop(notifyPhone:", "func togglePhoneVoice()")
        retry = section("private func scheduleCaptureRecovery(", "private func startWatchdog()")
        self.assertIn("startEpoch &+= 1", stop)
        self.assertIn("self.startEpoch == epoch", retry)
        self.assertIn('guard isRecording, mode == "translate", !audioInterrupted', retry)
        self.assertIn("captureID = nil", stop)
        self.assertIn("guard self.captureID == captureID", SOURCE)

    def test_dim_and_wake_use_link_recovery_without_restart(self):
        scene = section("func sceneChanged(", "func session(")
        self.assertEqual(scene.count("checkTranslationLink()"), 2)
        link = section("private func checkTranslationLink()", "func start(mode:")
        for forbidden in ("audioEngine.stop", "setActive", "startAudioCapture", "self.stop("):
            self.assertNotIn(forbidden, link)
        self.assertLess(link.index("flushBacklog()"), link.index("requestPhoneResumeIfNeeded()"))
        self.assertNotIn("backlog.removeAll()", link)

    def test_late_probe_reply_cannot_override_newer_reconnect_or_stop(self):
        probe = section("private func requestPhoneResumeIfNeeded()", "func stop(")
        self.assertIn("now - resumeProbeSentAt >= linkReplyDeadline", probe)
        self.assertEqual(probe.count("self.resumeProbeID == probeID"), 2)
        self.assertEqual(probe.count("self.startEpoch == epoch"), 2)
        self.assertIn("resumeProbeSentAt = now", probe)
        stop = section("func stop(notifyPhone:", "func togglePhoneVoice()")
        self.assertIn("resumeProbeID = nil", stop)

    def test_live_capture_rechecks_the_link_even_when_the_ui_timer_waits(self):
        enqueue = section("private func enqueue(", "private func nudgePhoneLinkFromCapture()")
        self.assertLess(enqueue.index("flushBacklog()"), enqueue.index("nudgePhoneLinkFromCapture()"))
        nudge = section("private func nudgePhoneLinkFromCapture()", "private func pruneBacklog()")
        for contract in (
            "let capture = captureID", "!phoneReceiverReady || !session.isReachable",
            "now - lastLinkNudgeAt >= 3", "lastLinkNudgeAt = now",
            'self.isRecording, self.mode == "translate", !self.audioInterrupted',
            "self.packetSessionID == packetSession && self.captureID == capture",
            "self.requestPhoneResumeIfNeeded()",
        ):
            self.assertIn(contract, nudge)
        for action in ("stop()", "startAudioCapture", "setActive", "removeAll"):
            self.assertNotIn(action, nudge)
        start = section("func start(mode:", "private func attemptPendingStart()")
        self.assertIn("lastLinkNudgeAt = -.infinity", start)

    def test_stalled_ack_expires_without_replaying_batch(self):
        enqueue = section("private func enqueue(", "private func pruneBacklog()")
        self.assertIn("flushBacklog()", enqueue)  # tap delivery, not only the UI watchdog
        flush = section("private func flushBacklog()", "private func finishAudioBatch(")
        self.assertIn("now - outstandingBatchSentAt >= linkReplyDeadline", flush)
        self.assertNotIn("backlog.insert", flush)
        self.assertIn("phoneReceiverReady = false", flush)
        self.assertIn("reportPhoneAudio(accepted: false", flush)
        send = section("private func flushBacklog()", "private func reportPhoneAudio(")
        self.assertIn("outstandingBatchSentAt = ProcessInfo.processInfo.systemUptime", send)
        self.assertIn("self.outstandingBatch == batchID", send)


if __name__ == "__main__":
    unittest.main()
