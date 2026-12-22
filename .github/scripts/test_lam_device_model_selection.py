"""Source integration tests for the active Sarah Engine pack and model display."""
from pathlib import Path
import re
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
content = (APP / "ContentView.swift").read_text()
settings = (APP / "Views/SettingsView.swift").read_text()
legacy = (APP / "Views/LAMLegacyHomeView.swift").read_text()
runtime = (APP / "Services/AIService.swift").read_text()
downloader = (APP / "Services/BackgroundModelDownloader.swift").read_text()
names = dict(re.findall(r'"(iPhone[\d,]+)": "([^"]+)"', content))


class DeviceModelSelection(unittest.TestCase):
    def test_device_names_include_old_and_new_variants(self):
        for code, name in {
            "iPhone9,1": "iPhone 7", "iPhone9,3": "iPhone 7", "iPhone9,4": "iPhone 7 Plus",
            "iPhone11,8": "iPhone XR", "iPhone12,1": "iPhone 11",
            "iPhone14,7": "iPhone 14", "iPhone15,2": "iPhone 14 Pro",
            "iPhone18,3": "iPhone 17",
        }.items():
            self.assertEqual(names[code], name)
        self.assertIn('if deviceIdentifier.hasPrefix("iPhone")', content)

    def test_simulator_environment_cannot_override_real_hardware(self):
        self.assertRegex(content, r'#if targetEnvironment\(simulator\)\s+if let simulated')
        self.assertIn('guard uname(&system) == 0 else', content)

    def test_ram_gate_applies_even_to_known_devices(self):
        body = content.split("static func packTier", 1)[1].split("static var tier", 1)[0]
        self.assertIn("deviceNames[identifier] != nil, memory >=", body)
        self.assertIn('identifier.hasPrefix("iPhone9,")', body)
        self.assertIn('memory >= 5_200_000_000 else { return "Lite" }', body)
        self.assertIn('profile == "Lite" ? liteChat : standardChat', content)

    def test_download_plan_uses_one_chat_and_required_voice_files(self):
        self.assertIn('profile == "Legacy" ? legacyChat', content)
        self.assertIn('var assets = [chat, liteSpeech]', content)
        self.assertIn('LiveWhisperTranscriber.enhancement(for: identifier)', content)
        self.assertIn('recommended.allSatisfy { installed($0) != nil }', content)
        self.assertIn('recommended.filter { installed($0) == nil }', content)
        self.assertIn('guard (!isInstalling || restoring), !Self.ready else { return }', content)
        self.assertIn('if let pack = SarahEnginePackInstaller.chatURL', downloader)
        self.assertIn('modelURL.lastPathComponent == LegacyBundledModel.basename + ".gguf"', runtime)
        self.assertIn('compact: useCompactRuntime', runtime)

    def test_legacy_question_is_visible_before_inference_and_failure_is_visible(self):
        ask = legacy.split("private func ask(", 1)[1].split("guard let model else", 1)[1]
        self.assertLess(ask.index("history.append(turn, to: conversationID)"), ask.index("QwenLocalCodeRuntime.shared.generate("))
        self.assertIn("history.answer(response, to: turn.id, in: conversationID, agentName: replyingAgent.displayName)", ask)
        self.assertIn("history.answer(error.localizedDescription, to: turn.id, in: conversationID)", ask)
        self.assertNotIn('"Modèle prêt"', legacy)

    def test_settings_use_the_same_source_as_the_installer(self):
        self.assertNotIn('HardwareDetector.recommendModel()', settings)
        self.assertIn('value: SarahEnginePackInstaller.textModelStatus', settings)
        self.assertIn('SarahEnginePackInstaller.detectedDeviceName', settings)
        self.assertIn('SarahEnginePackInstaller.detectedDeviceName', legacy)


if __name__ == "__main__":
    unittest.main()
