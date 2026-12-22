"""Cross-target checks for module preferences and alternate entry points."""
from pathlib import Path
import unittest

app = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
read = lambda name: (app / name).read_text()
home = read("ContentView.swift")
old = read("Views/LAMLegacyHomeView.swift")
chat = read("Views/ChatScreenView.swift")
model = read("ViewModels/ChatViewModel.swift")
settings = read("Views/SettingsView.swift")
watch = read("../SarahiaWatch/SarahiaWatchApp.swift")
bridge = read("Services/SarahWatchBridge.swift")


class Visibility(unittest.TestCase):
    def test_controls_accessible_even_after_install(self):
        for source in (home, old, settings):
            self.assertIn("LAMModuleControls()", source)
        for key in ("visionKey", "pianoKey"):
            self.assertIn("@AppStorage(LAMModules." + key + ")", home)
        self.assertIn("LAMModuleControls()", home.split("struct SarahEngineInstallerView:", 1)[1])

    def test_vision_off_keeps_chat_and_builder(self):
        self.assertRegex(chat, r"if visionEnabled \{\s+BureauOvaleView")
        self.assertRegex(chat, r'if visionEnabled \{\s+LAMHomeChrome.mode\(\s+"Vision"')
        self.assertRegex(old, r'if visionEnabled \{\s+LAMHomeChrome.mode\("Vision"')
        self.assertIn("if visionEnabled && visionOpened", old)
        self.assertIn("if tab == .studio { tab = .chat }", old)
        self.assertIn("viewModel.leaveDisabledOffice()", chat)
        self.assertIn("finishWebsiteHandoff(pending.messageID)", model)
        self.assertIn("isShowingBureau = LAMModules.vision", model)
        self.assertNotIn("isShowingBureau = true", model)

    def test_piano_disabled_on_both_devices(self):
        self.assertRegex(settings, r"if pianoEnabled \{\s+NavigationLink\(destination: PianoBluetoothPicker")
        self.assertIn("if !enabled { pianoInput.stop() }", bridge)
        self.assertIn("guard LAMModules.piano else", bridge)
        self.assertIn("var context = session.applicationContext", bridge)
        self.assertIn("session.updateApplicationContext(context)", bridge)
        for source in (watch, read("Models/AgentType.swift")):
            self.assertIn('"lam.modules.piano.v1"', source)
        self.assertIn("self.applyModuleSettings(session.receivedApplicationContext)", watch)
        self.assertIn("if !enabled { stopPiano() }", watch)
        self.assertIn("path.contains(.card(.piano))", watch)
        self.assertIn("guard pianoEnabled, pianoID == nil", watch)
        self.assertIn("through: Double(cards.count - 1)", watch)
        self.assertIn(".filter { $0 != .piano || link.pianoEnabled }", watch)


if __name__ == "__main__":
    unittest.main()
