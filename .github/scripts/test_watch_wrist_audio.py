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
        inactive = section("func didEnterBackground()", "func didBecomeActive()")
        self.assertIn("flushBacklog()", inactive)
        for action in ("stop()", "setActive", "recoverCaptureIfNeeded", "startAudioCapture"):
            self.assertNotIn(action, inactive)
        self.assertIn('mode == "translate" ? .record : .playAndRecord', SOURCE)

    def test_interruption_preserves_translation_intent_and_retries(self):
        audio = section("private func observeAudioInterruptions()", "private func scheduleCaptureRecovery(")
        self.assertIn("reason == .appWasSuspended || wasSuspended", audio)
        self.assertIn("scheduleCaptureRecovery(after: resumePromptly ? 0.20 : 1.0", audio)
        self.assertNotIn("self.stop()", audio)
        self.assertIn("self.audioEngine = AVAudioEngine()", audio)
        self.assertIn('let keepTranslationRequested = mode == "translate"', SOURCE)

    def test_stop_invalidates_scheduled_recovery_and_old_buffers(self):
        stop = section("func stop(notifyPhone:", "func togglePhoneVoice()")
        retry = section("private func scheduleCaptureRecovery(", "private func startWatchdog()")
        self.assertIn("startEpoch &+= 1", stop)
        self.assertIn("self.startEpoch == epoch", retry)
        self.assertIn('guard isRecording, mode == "translate", !audioInterrupted', retry)
        self.assertIn("captureID = nil", stop)
        self.assertIn("guard self.captureID == captureID", SOURCE)


if __name__ == "__main__":
    unittest.main()
