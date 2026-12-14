from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"
REPORT = (APP / "Views/LAMBugReportView.swift").read_text()


class BugReportContracts(unittest.TestCase):
    def test_native_app_window_and_settings_entries(self):
        self.assertIn("LAMFeedbackWindow(windowScene: windowScene)", (APP / "SarahIAApp.swift").read_text())
        self.assertIn("LAMBugReportView.swift in Sources */", (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text())
        for file in ("SettingsView.swift", "LAMLegacyHomeView.swift"):
            self.assertIn("Button { LAMBugReporter.present() }", (APP / "Views" / file).read_text())

    def test_explicit_foreground_only_app_snapshot(self):
        self.assertIn("motion == .motionShake", REPORT)
        self.assertIn("forKey: LAMBugReporter.shakeKey", REPORT)
        self.assertIn("shakeEnabled = false", REPORT)
        self.assertIn("window.windowScene?.activationState == .foregroundActive", REPORT)
        self.assertIn("containsSecureEntry(window) ? nil : snapshot(window)", REPORT)
        self.assertIn("window.drawHierarchy", REPORT)
        self.assertLess(REPORT.index("snapshot(window)"), REPORT.index("presenter.present(sheet"))
        for disallowed in ("ReplayKit", "URLSession", "CMMotionManager", "PHPhotoLibrary"):
            self.assertNotIn(disallowed, REPORT)

    def test_capture_is_optional_and_transfer_is_explicit(self):
        self.assertIn("self.screenshot = nil", REPORT)
        self.assertIn('Button("Partager le rapport…") { destination = .share }', REPORT)
        self.assertIn('Button("Préparer l’e-mail") { destination = .mail }', REPORT)
        self.assertIn("MFMailComposeViewController.canSendMail()", REPORT)
        self.assertIn("LAMBugReportEmail", REPORT)
        self.assertNotIn("identifierForVendor", REPORT)
        self.assertIn("if let screenshot { items.append(screenshot) }", REPORT)


if __name__ == "__main__":
    unittest.main()
