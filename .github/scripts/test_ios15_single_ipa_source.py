"""Source contracts only. An iPhone 7 run is still required."""
from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "SarahIA" / "SarahIA"
read = lambda path: path.read_text(encoding="utf-8")
legacy = read(APP / "Views/LAMLegacyHomeView.swift")


class LegacyBootstrap(unittest.TestCase):
    def test_existing_entry_selects_ui_before_hosting(self):
        startup = read(APP / "SarahIAApp.swift")
        modern, legacy_branch = startup.split("if #available(iOS 16.2, *) {\n            let home = ContentView(", 1)[1].split("} else {", 1)
        self.assertIn("UIHostingController(rootView: LAMAppearanceRoot", modern)
        self.assertIn("LAMStudioIncomingHost(content: home)", modern)
        self.assertIn("let home = LAMLegacyHomeView(showsAppearanceOnLaunch:", legacy_branch)
        self.assertIn("LAMStudioIncomingHost(content: home)", legacy_branch)
        self.assertNotIn("@main", legacy)
        proj = read(ROOT / "SarahIA/SarahIA.xcodeproj/project.pbxproj")
        self.assertIn("/* LAMLegacyHomeView.swift in Sources */", proj)
        levels = re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([\d.]+);", proj)
        activity = [line for line in proj.splitlines()
                    if "SarahPackActivity */ = {isa = XCBuildConfiguration" in line]
        self.assertEqual(len(activity), 2)
        self.assertTrue(all("IPHONEOS_DEPLOYMENT_TARGET = 16.2;" in line
                            for line in activity))
        self.assertTrue(levels and levels.count("16.2") == 2)
        self.assertEqual(set(levels) - {"16.2"}, {"15.5"})

    def test_plist_and_cocoapods_agree_with_device_floor(self):
        info = plistlib.loads((APP / "Info.plist").read_bytes())
        self.assertEqual(info["MinimumOSVersion"], "15.5")
        pod = read(ROOT / "SarahIA/Podfile")
        self.assertIn("platform :ios, '15.5'", pod)
        self.assertIn("pod 'GoogleMLKit/Translate', '8.0.0'", pod)
        self.assertNotIn("config.build_settings['IPHONEOS_DEPLOYMENT_TARGET']", pod)

    def test_translation_orientation_uses_ios15_fallback(self):
        orientation = read(APP / "Views/LiveTranslationView.swift").split("enum SarahTranslationOrientation", 1)[1]
        rotation = orientation.split("#if canImport(Translation)", 1)[0]
        self.assertLess(rotation.index("if #available(iOS 16.0, *)"), rotation.index("requestGeometryUpdate"))
        self.assertIn("UIViewController.attemptRotationToDeviceOrientation()", rotation)

    def test_legacy_uses_the_shared_pack(self):
        self.assertIn('SarahEnginePackInstaller.chatURL', legacy)
        self.assertIn('SarahEnginePackInstaller.compactFallbackURL', legacy)
        self.assertNotIn('folder = "LegacyModels"', legacy)
        for not_legacy in ("URLSession", "download", "NavigationStack", "PhotosPicker"):
            code = "\n".join(line for line in legacy.splitlines() if not line.lstrip().startswith("//"))
            self.assertNotIn(not_legacy, code)

    def test_light_scene_retains_roster_table_and_power_limits(self):
        self.assertIn("case sarah, nathan, ethel, yohan, raphael", legacy)
        self.assertIn("for index in 0..<5", legacy)
        self.assertIn("SCNCylinder(radius: 0.88", legacy)
        self.assertIn(".antialiasingMode = .none", legacy)
        self.assertIn("tab == .studio && !drawerOpen && scenePhase == .active", legacy)

    def test_lite_translation_uses_the_real_session_without_automatic_mic(self):
        view = legacy.split("private struct LegacyTranslateLiveView", 1)[1].split("private enum LiteOfficeAgent", 1)[0]
        self.assertIn("LiveTranslationSession.shared", view)
        self.assertIn("session.startPhone(voiceEnabled: readsTranslation)", view)
        self.assertIn("if session.isActive { session.stop() }", view)
        self.assertIn("item.attribution", view)
        self.assertIn("guard fromWatchNotice || (current.isActive && current.microphoneSource == .watch)", legacy)
        self.assertNotIn(".onAppear", view)
        self.assertNotIn(".onDisappear", view)

    def test_local_desktop_package_has_ios15_navigation_without_changing_pairing(self):
        root = ROOT / "ios/SarayaDesktopBridge"
        self.assertIn("platforms: [.iOS(.v15)]", read(root / "Package.swift"))
        scanner = read(root / "Sources/SarayaDesktopBridge/ConnectionSettingsView.swift")
        self.assertIn("if #available(iOS 16, *) {\n                NavigationStack { scannerContent }", scanner)
        self.assertIn("NavigationView { scannerContent }", scanner)
        self.assertEqual(scanner.count("pairFromSixRingScan"), 1)
        self.assertEqual(scanner.count("scanOrbital"), 1)

    def test_shared_runtime_only_reduces_the_explicit_compact_path(self):
        engine = read(APP / "Services/AIService.swift")
        self.assertIn("compact: Bool = false", engine)
        self.assertIn("if compact { modelParams.n_gpu_layers = 0 }", engine)
        self.assertIn("compact ? 512 : SarahEnginePackInstaller.contextTokens", engine)
        self.assertIn("compact ? 64 : 512", engine)
        self.assertIn("min(batchSize, tokens.count - consumed)", engine)
        self.assertIn("compact: true", legacy)


if __name__ == "__main__":
    unittest.main()
