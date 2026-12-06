"""Source-only checks for the iOS 27 system-authorized Sarah screen share."""
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"

class ScreenSharingTests(unittest.TestCase):
    def setUp(self):
        self.picker = (APP / "Services/LAMScreenCapture.swift").read_text()
        self.voice = (APP / "ViewModels/ChatViewModel.swift").read_text()
        self.orb = (APP / "Views/VoiceOrbModalView.swift").read_text()

    def test_requires_new_sdk_runtime_device_and_explicit_voice_action(self):
        self.assertIn("compiler(>=6.4)", self.picker)
        self.assertIn("canImport(ScreenCaptureKit)", self.picker)
        self.assertIn("!targetEnvironment(simulator)", self.picker)
        self.assertIn("@available(iOS 27.0, *)", self.picker)
        self.assertIn("isContinuousConversationActive", self.voice.split("func requestVoiceScreen()", 1)[1].split("func stopVoiceScreen", 1)[0])
        self.assertIn("viewModel.requestVoiceScreen()", self.orb)
        self.assertIn("picker.present()", self.picker)
        self.assertIn("self?.accept(filter, for: stream)", self.picker)

    def test_frames_local_and_ephemeral(self):
        self.assertIn("type: .screen, sampleHandlerQueue: .main", self.picker)
        self.assertIn("streaming.capturesAudio = false", self.picker)
        self.assertIn("now)", self.picker)
        self.assertIn("frame.uptime <= 5", self.picker)
        for capability in ("URLSession", "FileManager", "SCRecordingOutput", "type: .microphone"):
            self.assertNotIn(capability, self.picker)
        answer = self.voice.split("private func answerVoiceScreenQuestion", 1)[1].split("let commands", 1)[1].split("prefix(300)", 1)[0]
        self.assertIn("extractTextAsync(snapshot.image)", answer)
        self.assertNotIn("appendMessage", answer)
        self.assertNotIn("sendMessage", answer)

    def test_image_only_fallback_is_conservative_and_local(self):
        image = self.picker.split("enum LAMScreenImageSummary", 1)[1]
        self.assertIn("VNClassifyImageRequest()", image)
        self.assertIn("top.confidence >= 0.85", image)
        self.assertIn("frenchLabels[top.identifier]", image)
        for forbidden in ("VNDetectBarcodesRequest", "URLSession", "FileManager", "VNDetectFace"):
            self.assertNotIn(forbidden, image)
        answer = self.voice.split("private func answerVoiceScreenQuestion", 1)[1].split("public init()", 1)[0]
        self.assertLess(answer.index("if !visibleText.isEmpty"), answer.index("likelyVisibleObject(in: pixels)"))
        self.assertGreaterEqual(answer.count("isCurrentFrameEpoch(snapshot.epoch, for: session)"), 2)
        self.assertIn("L’image à l’écran semble montrer", answer)
        self.assertIn("assez de certitude", answer)

    def test_stop_and_background_lifetime(self):
        stop = self.voice.split("public func stopVoiceConversation", 1)[1].split("public func speakMessage", 1)[0]
        self.assertIn("stopVoiceScreen()", stop)
        self.assertIn("if !viewModel.hasApprovedVoiceScreen { viewModel.stopVoiceConversation() }", self.orb)
        self.assertIn("frame = nil", self.picker)
        self.assertIn("try? await previous.stopCapture()", self.picker)
        self.assertIn("self.owner == session, self.stream === next", self.picker)

    def test_target_and_permissions(self):
        project = (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text()
        self.assertIn("/* LAMScreenCapture.swift in Sources */,", project)
        manifest = plistlib.loads((APP / "Info.plist").read_bytes())
        self.assertIn("screen-capture", manifest["UIBackgroundModes"])
        self.assertIn("audio", manifest["UIBackgroundModes"])
        self.assertIn("NSScreenCaptureUsageDescription", manifest)

if __name__ == "__main__":
    unittest.main()
