"""Prove the iOS 15 compatibility entry point uses the shared pack screen."""
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
legacy = (APP / "Views" / "LAMLegacyHomeView.swift").read_text(encoding="utf-8")
app = (APP / "SarahIAApp.swift").read_text(encoding="utf-8")
content = (APP / "ContentView.swift").read_text(encoding="utf-8")


class LegacyPackEntry(unittest.TestCase):
    def test_ios15_root_presents_same_engine_installer(self):
        self.assertIn("@available(iOS 15.0, *)\nstruct LAMLegacyHomeView", legacy)
        self.assertIn("UIHostingController(rootView: LAMLegacyHomeView())", app)
        self.assertRegex(legacy, r'Button\s*\{\s*showEngineInstaller = true\s*\}\s*label:')
        self.assertIn('.accessibilityIdentifier("legacy.sarah-engine.open")', legacy)
        self.assertRegex(legacy, r'\.sheet\(isPresented: \$showEngineInstaller\)\s*\{\s*SarahEngineInstallerView\(engine: SarahEnginePackInstaller.shared\)')
        self.assertIn("SarahEngineInstallerView(engine: engine)", content)
        self.assertIn("@StateObject private var engine = SarahEnginePackInstaller.shared", content)

    def test_legacy_reconciles_real_system_transfer_on_foreground(self):
        did_become_active = app.split("func sceneDidBecomeActive(", 1)[1].split(
            "func sceneDidEnterBackground(", 1
        )[0]
        self.assertIn("SarahEnginePackInstaller.shared.resumeAfterForegrounding()", did_become_active)
        self.assertNotIn("#available(iOS 16.2", did_become_active)

    def test_engine_link_is_recoverable_before_legacy_view_mounts(self):
        self.assertIn('Notification.Name("SarahEngineShowProgress")', app)
        self.assertIn('url.scheme?.lowercased() == "localagentllm", host == "engine"', app)
        route = app.split('host == "engine"', 1)[1].split('return', 1)[0]
        self.assertLess(route.index("pendingEngineProgressPresentation = true"),
                        route.index("post(name: engineProgressNotification"))
        self.assertIn(".onAppear(perform: presentPendingEngineProgress)", legacy)
        self.assertIn("publisher(for: AppDelegate.engineProgressNotification)", legacy)
        self.assertIn("guard AppDelegate.consumeEngineProgressPresentation()", legacy)

    def test_signed_legacy_model_no_redownload(self):
        self.assertIn('identifier.hasPrefix("iPhone9,")', content)
        self.assertIn('guard tier == "Legacy" else { return nil }', content)
        self.assertIn("static var chatURL: URL? { bundledLiteChatURL ?? installed(recommended[0]) }", content)
        self.assertIn("if bundledLiteChatURL != nil { return 0 }", content)
        self.assertIn("model = LegacyBundledModel.locate()", legacy)


if __name__ == "__main__":
    unittest.main()
