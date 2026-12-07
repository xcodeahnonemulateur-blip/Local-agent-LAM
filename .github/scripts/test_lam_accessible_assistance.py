"""Source contracts for the local accessible action review."""
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"


class AssistedActionSourceContract(unittest.TestCase):
    def test_chat_only_prepares_actions_before_sending_history(self):
        model = (APP / "ViewModels/ChatViewModel.swift").read_text()
        body = model.split("private func sendMessage(_ explicitText: String?, isSpokenInput: Bool)", 1)[1]
        preflight = body.split("aiService.syncHistoryFromMessages", 1)[0]
        self.assertIn("Self.assistedAction(text)", preflight)
        self.assertIn("self.assistanceRequest = action", preflight)
        self.assertNotIn("AlarmManager", preflight)
        self.assertNotIn("UIApplication.shared.open", preflight)
        self.assertIn("self.pendingAssistanceID == action.id", preflight)

    def test_explicit_system_handoffs_and_stop(self):
        editor = (APP / "Views/AssistedActionsView.swift").read_text()
        for key in ("MFMessageComposeViewController", "CNContactPickerViewController", "Confirmer", "AlarmManager",
                    "Tout arrêter", "onEmergencyStop()", "Continuer pour appeler"):
            self.assertIn(key, editor)
        self.assertNotIn("requestAccess(for: .contacts)", editor)
        model = (APP / "ViewModels/ChatViewModel.swift").read_text()
        stop = model.split("func stopAssistance()", 1)[1].split("static func videoLinkForReview", 1)[0]
        for key in ("pendingAssistanceID = nil", "assistanceRequest = nil", "stopVoiceConversation()", "cancelCurrentGeneration()"):
            self.assertIn(key, stop)
        self.assertIn('accessibilityIdentifier("sarah.voice.stopEverything")',
                      (APP / "Views/VoiceOrbModalView.swift").read_text())

    def test_alarm_and_photo_permission_keys(self):
        manifest = plistlib.loads((APP / "Info.plist").read_bytes())
        self.assertIn("NSAlarmKitUsageDescription", manifest)
        self.assertIn("NSPhotoLibraryAddUsageDescription", manifest)
        self.assertIn("/* AssistedActionsView.swift in Sources */,",
                      (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text())

    def test_voice_does_not_capture_screen(self):
        manifest = plistlib.loads((APP / "Info.plist").read_bytes())
        self.assertNotIn("screen-capture", manifest["UIBackgroundModes"])
        self.assertNotIn("NSScreenCaptureUsageDescription", manifest)
        self.assertFalse((APP / "Services/LAMScreenCapture.swift").exists())
        orb = (APP / "Views/VoiceOrbModalView.swift").read_text()
        self.assertNotIn("requestVoiceScreen", orb)
        self.assertIn("viewModel.stopVoiceConversation()", orb.split("UIApplication.didEnterBackgroundNotification", 1)[1])
        model = (APP / "ViewModels/ChatViewModel.swift").read_text()
        self.assertNotIn("answerVoiceScreenQuestion", model)
        self.assertIn("self.sendMessage(cleaned, isSpokenInput: true)", model)


if __name__ == "__main__":
    unittest.main()
