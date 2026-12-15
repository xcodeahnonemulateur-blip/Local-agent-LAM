from pathlib import Path
import unittest
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"
REPORT = (APP / "Views/LAMBugReportView.swift").read_text()


class BugReportContracts(unittest.TestCase):
    def test_foreground_sensor_and_drawer_fallback(self):
        app = (APP / "SarahIAApp.swift").read_text()
        self.assertIn("LAMFeedbackWindow(windowScene: windowScene)", app)
        self.assertIn("sceneDidBecomeActive", app)
        self.assertIn("?.startReportMotion()", app)
        for lifecycle in ("sceneWillResignActive", "sceneDidDisconnect", "sceneDidEnterBackground"):
            block = app.split("func " + lifecycle, 1)[1].split("}", 1)[0]
            self.assertIn("?.stopReportMotion()", block)
        self.assertIn("LAMBugReportView.swift in Sources */", (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text())
        self.assertIn("NSMotionUsageDescription", (APP / "Info.plist").read_text())
        for file in ("SidebarView.swift", "LAMLegacyHomeView.swift"):
            self.assertIn("LAMBugReporter.present()", (APP / "Views" / file).read_text())
        for file in ("SettingsView.swift", "LAMLegacyHomeView.swift"):
            self.assertNotRegex((APP / "Views" / file).read_text(), 'settings.bugReport')
        for removed in ("lam.report.shakeEnabled", "motionEnded", "applicationSupportsShakeToEdit"):
            self.assertNotIn(removed, REPORT)

    def test_single_detector_with_local_optional_snapshot(self):
        for required in ("CMMotionManager()", "motion.isDeviceMotionAvailable",
                         "startDeviceMotionUpdates()", "stopDeviceMotionUpdates()",
                         "poll?.invalidate()", "shakes.reset()", "sample.userAcceleration",
                         "activationState == .foregroundActive"):
            self.assertIn(required, REPORT)
        self.assertEqual(REPORT.count("startDeviceMotionUpdates()"), 1)
        self.assertIn("containsSecureEntry(window) ? nil : snapshot(window)", REPORT)
        self.assertIn("window.drawHierarchy", REPORT)
        self.assertLess(REPORT.index("snapshot(window)"), REPORT.index("presenter.present(sheet"))
        for disallowed in ("ReplayKit", "URLSession", "PHPhotoLibrary"):
            self.assertNotIn(disallowed, REPORT)

    def test_capture_is_optional_and_send_never_leaves_the_form(self):
        self.assertIn("self.screenshot = nil", REPORT)
        self.assertIn('Button("Envoyer") { showLocalOnlyNotice = true }', REPORT)
        self.assertIn('.disabled(trimmed.isEmpty)', REPORT)
        self.assertIn('.alert("Rapport non envoyé", isPresented: $showLocalOnlyNotice)', REPORT)
        self.assertIn('TextField("Ton nom (facultatif)", text: $reporterName)', REPORT)
        for channel in ("LAMBugReportShare", "UIActivityViewController", "ShareLink", "setToRecipients",
                        "URLSession", "openURL", "UIPasteboard", "FileManager", "UserDefaults"):
            self.assertNotIn(channel, REPORT)
        self.assertNotIn("identifierForVendor", REPORT)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_distinct_shakes_hysteresis_resume_and_debounce(self):
        timing = REPORT.split("// MARK: - Double-shake fixture (Swift without UIKit)")[1].split("// MARK: - Foreground-only Core Motion listener")[0]
        fixture = """
func verify(_ name: String, _ points: [(Double, Double, Double, Double)], _ expected: [Double]) {
    var detector = LAMDoubleShake()
    let found = points.compactMap { x, y, z, t in
        detector.observe(x: x, y: y, z: z, at: t) ? t : nil
    }
    precondition(found == expected, name)
}
verify("alternative axes, double triggers once", [(0.2, 0, 0, 0), (1.3, 0, 0, 0.04), (-1.2, 0, 0, 0.14), (0.15, 0, 0, 0.22), (0.15, 0, 0, 0.28), (0, 1.1, 0, 0.38), (0, -1.1, 0, 0.5), (1.2, 0, 0, 0.6), (-1.3, 0, 0, 0.74)], [0.5])
verify("one continuous shake", [(1.2, 0, 0, 0), (-1.2, 0, 0, 0.14), (1.2, 0, 0, 0.22), (-1.3, 0, 0, 0.34), (1.2, 0, 0, 0.44), (-1.3, 0, 0, 0.54), (0, 0, 0, 0.68)], [])
verify("normal walking or sustained acceleration", [(0.5, 0, 0, 0), (-0.45, 0, 0, 0.09), (0.55, 0, 0, 0.21), (1.15, 0, 0, 0.29), (1.2, 0, 0, 0.39), (1, 0, 0, 0.49), (1.2, 0, 0, 0.6), (0.2, 0, 0, 0.7)], [])
verify("non-monotonic timestamps", [(1, 0, 0, 0), (-1.1, 0, 0, 0.09), (1.2, 0, 0, 0.09), (-1.2, 0, 0, 0.01), (1.3, 0, 0, 0.13), (-1.3, 0, 0, 0.24), (0, 0, 0, 0.3)], [])
verify("interruption drops pending shake", [(1.2, 0, 0, 0), (-1.2, 0, 0, 0.1), (0, 0, 0, 0.25), (1.3, 0, 0, 0.81), (-1.3, 0, 0, 0.9), (0, 0, 0, 1.04), (-1.3, 0, 0, 1.12), (1.3, 0, 0, 1.24)], [1.24])
verify("one direction bump is not even one shake", [(1.5, 0, 0, 0), (0, 0, 0, 0.1), (1.5, 0, 0, 0.2), (0, 0, 0, 0.3), (0, 0, 0, 0.7)], [])
verify("too-late second shake becomes first", [(1.1, 0, 0, 0), (-1.1, 0, 0, 0.11), (0, 0, 0, 0.3), (0, 0, 0, 0.5), (0, 0, 0, 0.7), (0, 0, 0, 0.9000000000000001), (0, 0, 0, 1.1), (0, 0, 0, 1.3), (0, 0, 0, 1.5000000000000002), (0, 0, 0, 1.7000000000000002), (0, 0, 0, 1.9000000000000001), (0, 0, 0, 2.1), (0, 0, 0, 2.3), (1.2, 0, 0, 2.43), (-1.3, 0, 0, 2.55)], [])
var resetOnInactive = LAMDoubleShake()
precondition(!resetOnInactive.observe(x: 1.2, y: 0, z: 0, at: 0))
precondition(!resetOnInactive.observe(x: -1.2, y: 0, z: 0, at: 0.1))
resetOnInactive.reset()
precondition(!resetOnInactive.observe(x: 0, y: 0, z: 0, at: 0.25))
precondition(!resetOnInactive.observe(x: 1.2, y: 0, z: 0, at: 0.35))
precondition(!resetOnInactive.observe(x: -1.2, y: 0, z: 0, at: 0.45))
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text(timing + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)


if __name__ == "__main__":
    unittest.main()
