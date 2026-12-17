import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
PHONE = ROOT / "SarahIA"
SHORTCUTS = (PHONE / "LAMSiriShortcuts.swift").read_text()
WATCH = (ROOT / "SarahiaWatch/SarahiaWatchApp.swift").read_text()
IOS = (PHONE / "ContentView.swift").read_text()
LEGACY = (PHONE / "Views/LAMLegacyHomeView.swift").read_text()
PROJECT = (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text()

class SiriShortcutContracts(unittest.TestCase):
    def test_both_app_targets_compile_the_provider(self):
        for suffix in ("in Sources */", "in Sources (Watch) */"):
            self.assertEqual(PROJECT.count("LAMSiriShortcuts.swift " + suffix), 2)
        self.assertIn("WATCHOS_DEPLOYMENT_TARGET = 10.0", PROJECT)
        self.assertIn("IPHONEOS_DEPLOYMENT_TARGET = 15.5", PROJECT)
        self.assertIn("@available(iOS 16.0, watchOS 9.2, *)", SHORTCUTS)

    def test_every_registered_phrase_includes_app_name(self):
        phrases = re.findall(r'phrases: \[(.*?)\]', SHORTCUTS)
        self.assertEqual(len(phrases), 5)
        for group in phrases:
            for phrase in re.findall(r'"([^"]+)"', group):
                self.assertEqual(phrase.count(r'\(.applicationName)'), 1)

    def test_phone_and_watch_core_routes(self):
        for intent, route in (("Translate", "translate"), ("Piano", "piano"), ("Voice", "voice")):
            with self.subTest(route=route):
                self.assertIn(f"LAMOpen{intent}Intent: AppIntent", SHORTCUTS)
                self.assertIn(f"request(.{route})", SHORTCUTS)
                self.assertIn(f"case .{route}:", IOS)
                self.assertIn(f"case .{route}:", LEGACY)
                self.assertIn(f"case .{route}: card = .{route}", WATCH)

    def test_route_waits_for_active_ui(self):
        for view in (IOS, LEGACY, WATCH):
            section = view.split("private func openSiriDestination()", 1)[1]
            self.assertLess(section.find("scenePhase == .active"), section.find("siriNavigation.take()"))
            if view != LEGACY:
                self.assertIn(".onAppear(perform: openSiriDestination)", view)
        self.assertIn("startupEngineDecisionResolved", IOS)
        self.assertIn("guard path != destination", WATCH)
        self.assertIn("if replace { path = [.card(card)] }", WATCH)

    def test_intents_are_foreground_navigation_only(self):
        intents = SHORTCUTS.split("struct LAMAppShortcuts:", 1)[0]
        self.assertEqual(intents.count("static let openAppWhenRun = true"), 5)
        for forbidden in ("sendMessage", "startRecording", "URLSession", "Staff", "delete"):
            self.assertNotIn(forbidden, intents)
        self.assertIn("if viewModel.inputText.trimmingCharacters", IOS)

    def test_phone_midi_releases_port_in_background(self):
        self.assertIn('if $0 != .active { stop() }', SHORTCUTS)
        self.assertIn("MIDIPortDispose(port)", SHORTCUTS)
        self.assertIn("self.generation == ticket", SHORTCUTS)

if __name__ == "__main__":
    unittest.main()
