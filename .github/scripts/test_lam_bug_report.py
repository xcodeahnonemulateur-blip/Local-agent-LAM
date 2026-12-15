from pathlib import Path
import unittest
import shutil
import subprocess
import tempfile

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
        self.assertIn("shakes.record(at: ProcessInfo.processInfo.systemUptime)", REPORT)
        self.assertIn("shakeEnabled = true", REPORT)
        self.assertIn("window.windowScene?.activationState == .foregroundActive", REPORT)
        self.assertIn("containsSecureEntry(window) ? nil : snapshot(window)", REPORT)
        self.assertIn("window.drawHierarchy", REPORT)
        self.assertLess(REPORT.index("snapshot(window)"), REPORT.index("presenter.present(sheet"))
        for disallowed in ("ReplayKit", "URLSession", "CMMotionManager", "PHPhotoLibrary"):
            self.assertNotIn(disallowed, REPORT)

    def test_capture_is_optional_and_transfer_is_explicit(self):
        self.assertIn("self.screenshot = nil", REPORT)
        self.assertIn('Button("Partager le rapport…") { showShare = true }', REPORT)
        self.assertIn('TextField("Ton nom (facultatif)", text: $reporterName)', REPORT)
        for channel in ("LAMBugReportEmail", "setToRecipients", "URLSession"):
            self.assertNotIn(channel, REPORT)
        self.assertNotIn("identifierForVendor", REPORT)
        self.assertIn("if let screenshot { items.append(screenshot) }", REPORT)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_double_shake_timing(self):
        timing = REPORT.split("// MARK: - Double-shake timing (shared by the source-level test)")[1].split("// MARK: - UIKit shake handling")[0]
        fixture = """
var gate = LAMDoubleShake()
precondition(!gate.record(at: 10.0))
precondition(!gate.record(at: 10.12))
precondition(gate.record(at: 10.9))
precondition(!gate.record(at: 11.1))
precondition(!gate.record(at: 13.0))
precondition(!gate.record(at: 15.4))
precondition(gate.record(at: 16.0))
gate.reset()
precondition(!gate.record(at: 16.3))
gate.reset()
precondition(!gate.record(at: 16.9))
precondition(gate.record(at: 18.7))
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text(timing + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)


if __name__ == "__main__":
    unittest.main()
