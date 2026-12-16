#!/usr/bin/env python3
"""Static regression checks for LAM's full-screen navigation and adaptive chrome."""
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(sys.argv.pop(1) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2])
APP = ROOT / "SarahIA" / "SarahIA"
FILES = {name: (APP / path).read_text() for name, path in {
    "root": "ContentView.swift", "drawer": "Views/SidebarView.swift",
    "legacy": "Views/LAMLegacyHomeView.swift", "studio": "Views/LAMAppStudioView.swift",
    "settings": "Views/SettingsView.swift", "simulator": "Views/LAMNativePhoneSimulator.swift",
}.items()}

def luminance(rgb: int) -> float:
    channels = [((rgb >> shift) & 255) / 255 for shift in (16, 8, 0)]
    channels = [c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4 for c in channels]
    return sum(c * w for c, w in zip(channels, (.2126, .7152, .0722)))

class FullScreenAppearance(unittest.TestCase):
    def test_feature_screens_use_full_screen_on_both_runtimes(self):
        for file, routes in {
            "root": ("isPresented: $isShowingSettings", "isPresented: $showEngineInstaller"),
            "drawer": ("item: $catalog",), "legacy": ("item: $presentedSheet",),
            "studio": ("item: $inspector", "item: $simulatorLaunch"),
            "settings": ("isPresented: $showsAccessibleAssistance",
                         "isPresented: $showsMotionDesign", "isPresented: $showInstaller"),
        }.items():
            for route in routes:
                with self.subTest(file=file, route=route):
                    self.assertIn(".fullScreenCover(" + route, FILES[file])
                    self.assertNotIn(".sheet(" + route, FILES[file])

    def test_voice_minimize_and_modal_exit_paths_are_preserved(self):
        for file, source in {
            "root": (".sheet(isPresented: $viewModel.isShowingVoiceOrbModal)", "didRequestVoiceTestFromSettings",
                     'accessibilityLabel(packText("Fermer"))'),
            "drawer": ('Button("Terminé") { catalog = nil }', "onDismiss: openPendingSkill"),
            "legacy": ('Button("Terminé") { presentedSheet = nil }',),
            "studio": ('Button("OK") { inspector = nil }',),
            "simulator": ('Button { dismiss() } label: { Label("Studio"',),
            "settings": ('Button("Terminé")', "saveVoiceSettingsAndDismiss()"),
        }.items():
            for text in source:
                self.assertIn(text, FILES[file])

    def test_no_forced_light_or_dark_at_screen_level(self):
        for name, text in FILES.items():
            choices = re.findall(r"\.preferredColorScheme\((.*)\)", text)
            allowed = {
                "root": ["(LAMAppearance(rawValue: stored) ?? .dark).colorScheme"],
                "legacy": ["colorScheme", "colorScheme"],
            }
            self.assertEqual(choices, allowed.get(name, []), name)
            self.assertNotIn(r".environment(\.colorScheme, .light)", text, name)
            self.assertNotIn(r".environment(\.colorScheme, .dark)", text, name)

    def test_chrome_paired_colors_meet_normal_text_contrast(self):
        c = dict((name, (int(l, 16), int(d, 16))) for name, l, d in re.findall(
            r"static let (\w+) = adaptive\(0x([A-F0-9]+), 0x([A-F0-9]+)\)", FILES["drawer"]
        ))
        for fg, bg in (("ink", "background"), ("ink", "card"), ("ink", "rose"),
                       ("muted", "background"), ("muted", "card"), ("accent", "rose")):
            for i in (0, 1):
                a, b = sorted(luminance(c[n][i]) for n in (fg, bg))
                self.assertGreaterEqual((b + .05) / (a + .05), 4.5, (fg, bg, i))

    def test_project_canvas_keeps_its_authored_colors(self):
        self.assertIn("static func fill(_ hex: String) -> Color", FILES["studio"])
        self.assertIn("let n = UInt32(hex.dropFirst(), radix: 16)", FILES["studio"])

if __name__ == "__main__":
    unittest.main()
