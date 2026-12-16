#!/usr/bin/env python3
"""Regressions for both iPhone entry points and one explicit theme confirmation."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"

def read(name):
    return (APP / name).read_text(encoding="utf-8")

class AppearanceTests(unittest.TestCase):
    def setUp(self):
        self.shared = read("ContentView.swift")
        self.legacy = read("Views/LAMLegacyHomeView.swift")
        self.scene = read("SarahIAApp.swift")
        self.controls = self.shared.split("struct LAMAppearanceChoice:", 1)[1].split(
            "struct LAMAppearanceSettingsToggle", 1
        )[0]

    def test_exactly_one_preference_and_explicit_confirmation(self):
        self.assertEqual(self.shared.count('"lam.app.appearance.v1"'), 1)
        self.assertIn("preferredColorScheme((LAMAppearance(rawValue: stored) ?? .dark).colorScheme)", self.shared)
        options = self.controls.split("private var options", 1)[1]
        self.assertIn("draft = appearance", options)
        self.assertNotIn("stored =", options)
        self.assertEqual(self.controls.count("stored = draft.rawValue"), 1)
        self.assertRegex(self.controls, r'Button \{\s+stored = draft\.rawValue\s+onConfirm\(\)\s+\} label: \{\s+Text\("Continuer"\)')
        self.assertIn('draft = LAMAppearance(rawValue: stored) ?? .dark', self.controls)
        self.assertIn(".isAccessibilityCategory", self.controls)

    def test_both_entry_points_use_installer_or_compact_prompt(self):
        self.assertEqual(self.scene.count("LAMAppearanceRoot(content:"), 2)
        session = read("Services/SessionTimeoutManager.swift")
        self.assertLess(session.index("hadLaunchedBeforeCurrentProcess = hasLaunchedBefore"),
                        session.index("defaults.set(true, forKey: hasLaunchedBeforeKey)"))
        for source in (self.shared, self.legacy):
            self.assertIn("case .prompt: showAppearancePrompt = true", source)
            self.assertIn(".lamAppearancePrompt(isPresented: $showAppearancePrompt)", source)
            self.assertIn("!interruptedAppearanceLaunch", source)
            self.assertIn("!LiveTranslationSession.shared.isActive", source)
        self.assertIn("case .installer: showEngineInstaller = true", self.shared)
        self.assertIn("case .installer: presentedSheet = .engine", self.legacy)
        for event in ("connectionOptions.urlContexts.isEmpty", "connectionOptions.notificationResponse == nil"):
            self.assertIn(event, self.scene)
        prompt = self.shared.split("struct LAMAppearancePromptModifier", 1)[1].split("extension View", 1)[0]
        self.assertIn(".overlay(alignment: .bottom)", prompt)
        self.assertIn(".allowsHitTesting(!isPresented)", prompt)
        self.assertIn("isPresented = false", prompt)
        self.assertNotIn("install()", prompt)

    def test_chooser_follows_progress_and_settings_saves_immediately(self):
        engine = self.shared.split("struct SarahEngineInstallerView:", 1)[1]
        self.assertLess(engine.index("ProgressView(value:"), engine.index('LAMAppearanceChoice(title: "Apparence")'))
        self.assertIn("else { engine.install() }", engine)
        for source in (self.legacy, read("Views/SettingsView.swift")):
            self.assertEqual(source.count("LAMAppearanceSettingsToggle()"), 1)
            position = source.index("LAMAppearanceSettingsToggle()")
            self.assertLess(position, source.index("destination: LAMLanguageSettingsView()", position))
        toggle = self.shared.split("struct LAMAppearanceSettingsToggle", 1)[1].split(
            "private struct LAMAppearancePromptModifier", 1
        )[0]
        self.assertIn("@AppStorage(LAMAppearance.storageKey)", toggle)
        self.assertIn("Toggle(isOn: darkMode)", toggle)
        self.assertIn("stored = $0 ? LAMAppearance.dark.rawValue : LAMAppearance.light.rawValue", toggle)
        self.assertNotIn("Continuer", toggle)
        self.assertIn(".preferredColorScheme(colorScheme)", self.legacy)
        self.assertNotIn(r".environment(\.colorScheme, .dark)", self.legacy)
        self.assertIn("usesLightTextField: usesLightComposer", read("Views/MessageBar.swift"))
        self.assertIn("Color.black : LAMInterfaceColors.background", read("Views/ChatScreenView.swift"))

    def test_presented_settings_observe_theme_without_reopening(self):
        presentation = self.shared.split("struct LAMAppearancePresentation", 1)[1].split(
            "/// The draft stays local", 1
        )[0]
        self.assertIn("@AppStorage(LAMAppearance.storageKey)", presentation)
        self.assertIn("(LAMAppearance(rawValue: stored) ?? .dark).colorScheme", presentation)
        self.assertIn(r".environment(\.colorScheme, scheme)", presentation)
        self.assertIn(".preferredColorScheme(scheme)", presentation)
        self.assertNotIn(".id(", presentation)
        modern = self.shared.split(".fullScreenCover(isPresented: $isShowingSettings", 1)[1].split(
            ".fullScreenCover(isPresented: $showEngineInstaller", 1
        )[0]
        self.assertRegex(modern, r"LAMAppearancePresentation \{\s+SettingsView\(")
        self.assertIn("LAMAppearancePresentation { menuSheet(item) }", self.legacy)
        self.assertNotIn("menuSheet(item).preferredColorScheme(colorScheme)", self.legacy)

    @unittest.skipUnless(shutil.which("swiftc"), "Swift compiler unavailable")
    def test_actual_startup_policy_with_swift(self):
        # Compile the actual pure policy from the SwiftUI file with only view fields removed.
        enum_source = self.shared.split("enum LAMAppearance: ", 1)[1].split(
            "/// One preference applies", 1
        )[0]
        pure = re.sub(r"^    var (?:colorScheme|title|symbol):.*\n", "", enum_source, flags=re.M)
        checks = """
assert(LAMAppearance.startup(existingInstallation: false, stored: "") == .installer)
assert(LAMAppearance.startup(existingInstallation: true, stored: "") == .prompt)
assert(LAMAppearance.startup(existingInstallation: false, stored: "light") == .none)
assert(LAMAppearance.startup(existingInstallation: true, stored: "dark") == .none)
assert(LAMAppearance.startup(existingInstallation: true, stored: "invalid") == .prompt)
"""
        with tempfile.TemporaryDirectory() as work:
            source = Path(work) / "main.swift"
            executable = Path(work) / "test-appearance"
            source.write_text("enum LAMAppearance: " + pure + checks)
            subprocess.run(["swiftc", str(source), "-o", str(executable)], check=True)
            subprocess.run([executable], check=True)

if __name__ == "__main__":
    unittest.main()
