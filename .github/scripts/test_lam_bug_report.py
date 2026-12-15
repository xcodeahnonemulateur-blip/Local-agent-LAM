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
                         "poll?.invalidate()", "shake.reset()", "sample.userAcceleration",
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
        self.assertIn('Text("Comment tu t’appelles ?")', REPORT)
        self.assertIn('Text("C’est quoi le problème ?")', REPORT)
        self.assertIn('TextEditor(text: $description).frame(height: 62)', REPORT)
        for channel in ("LAMBugReportShare", "UIActivityViewController", "ShareLink", "setToRecipients",
                        "URLSession", "openURL", "UIPasteboard", "FileManager", "UserDefaults"):
            self.assertNotIn(channel, REPORT)
        self.assertNotIn("identifierForVendor", REPORT)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_one_deliberate_shake_rejects_small_motion_and_repeats(self):
        timing = REPORT.split("// MARK: - Deliberate shake fixture (Swift without UIKit)")[1].split("// MARK: - Foreground-only Core Motion listener")[0]
        fixture = """
func verify(_ name: String, _ points: [(Double, Double, Double, Double)], _ expected: [Double]) {
    var detector = LAMSingleShake()
    let found = points.compactMap { sample -> Double? in
        let (t, x, y, z) = sample
        return detector.observe(x: x, y: y, z: z, at: t) ? t : nil
    }
    precondition(found == expected, name)
}
verify("one deliberate shake opens once", [(0, 0.1, 0, 0), (0.04, 1.35, 0, 0), (0.17, -1.16, 0, 0), (0.29, 1.43, 0, 0), (0.4, -1.4, 0, 0)], [0.17])
verify("walking is ignored", [(0, 0.75, 0, 0), (0.1, -0.86, 0, 0), (0.22, 0.96, 0, 0), (0.34, -0.99, 0, 0), (0.47, 0.72, 0, 0)], [])
verify("solitary bump ignored", [(0, 1.4, 0, 0), (0.1, 0.15, 0, 0), (0.22, 0, 0, 0), (0.38, 0.22, 0, 0), (0.52, 0.1, 0, 0)], [])
verify("no opposite impulse on original axis", [(0, 1.35, 0, 0), (0.12, 0, -1.41, 0), (0.22, 0, 1.45, 0), (0.34, 0, 0, 1.7)], [])
verify("stale and out-of-order samples cannot trigger", [(0, 0, 0, 1.35), (0, 0, 0, -1.28), (-0.1, 0, 0, -1.3), (0.34, 0, 0, -1.42), (0.48, 0, 0, 0)], [])
verify("reopening waits until cooldown and real quiet", [(0, 1.29, 0, 0), (0.12, -1.21, 0, 0), (0.24, 1.3, 0, 0), (0.39, -1.3, 0, 0), (0.54, 1.3, 0, 0), (0.69, -1.3, 0, 0), (0.84, 1.3, 0, 0), (0.99, -1.3, 0, 0), (1.14, 1.3, 0, 0), (1.29, -1.3, 0, 0), (1.44, 1.3, 0, 0), (1.59, -1.3, 0, 0), (1.74, 1.3, 0, 0), (1.88, -1.3, 0, 0), (2.07, 0, 0, 0), (2.14, 0, 0, 0), (2.24, 0, 1.26, 0), (2.36, 0, -1.2, 0)], [0.12, 2.36])
var resetOnInactive = LAMSingleShake()
precondition(!resetOnInactive.observe(x: 1.4, y: 0, z: 0, at: 0))
resetOnInactive.reset()
precondition(!resetOnInactive.observe(x: -1.4, y: 0, z: 0, at: 0.14))
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text(timing + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)


if __name__ == "__main__":
    unittest.main()
