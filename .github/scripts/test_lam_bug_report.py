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
        self.assertIn("containsSecureEntry(window) ? nil : window.withoutReportNotice { snapshot(window) }", REPORT)
        self.assertIn("window.drawHierarchy", REPORT)
        self.assertLess(REPORT.index("snapshot(window)"), REPORT.index("presenter.present(sheet"))
        self.assertIn("triggeredByShake ? store.draft.shouldCaptureOnShake : store.draft.isEmpty", REPORT)
        self.assertIn("window.syncArmedNotice()", REPORT)
        for disallowed in ("ReplayKit", "URLSession", "PHPhotoLibrary"):
            self.assertNotIn(disallowed, REPORT)

    def test_capture_is_optional_and_send_never_leaves_the_form(self):
        self.assertIn("$0.captures.remove(at: index)", REPORT)
        self.assertIn('Button { showLocalOnlyNotice = true }', REPORT)
        self.assertIn('.disabled(!hasMessage)', REPORT)
        self.assertIn('.alert("Rapport non envoyé", isPresented: $showLocalOnlyNotice)', REPORT)
        self.assertIn('TextField("Ton nom (facultatif)", text: name)', REPORT)
        self.assertIn('Text("Comment tu t’appelles ?")', REPORT)
        self.assertIn('Text("C’est quoi le problème ?")', REPORT)
        self.assertIn('.frame(height: 62)', REPORT)
        for channel in ("LAMBugReportShare", "UIActivityViewController", "ShareLink", "setToRecipients",
                        "URLSession", "openURL", "UIPasteboard", "UserDefaults", "identifierForVendor",
                        "PHPhotoLibrary"):
            self.assertNotIn(channel, REPORT)

    def test_draft_is_local_protected_and_capture_is_armed_by_explicit_button(self):
        self.assertIn('for: .applicationSupportDirectory', REPORT)
        self.assertIn('attributes.isExcludedFromBackup = true', REPORT)
        self.assertIn('options: [.atomic, .completeFileProtection]', REPORT)
        self.assertIn('var isArmed = false', REPORT)
        self.assertIn('captures.count <= 2', REPORT)
        self.assertIn('Button(role: .destructive) { showClearConfirm = true }', REPORT)
        self.assertIn('store.change(requireSave: true, { _ = $0.armCapture() })', REPORT)
        self.assertIn('store.loadIfNeeded()', REPORT)
        self.assertIn('return action()', REPORT)
        self.assertIn('notice?.isHidden = true', REPORT)

    @unittest.skipUnless(shutil.which("swift"), "Swift indisponible")
    def test_local_draft_does_not_replace_first_capture_and_round_trips(self):
        parts = REPORT.split("// MARK: - Bounded local report draft (Foundation-only fixture)")[1]
        model = parts.split("// MARK: - SwiftUI draft store")[0]
        fixture = """
var value = LAMReportDraft()
let first = Data([1, 2, 3])
let second = Data([4, 5, 6])
precondition(value.shouldCaptureOnShake)
precondition(!value.capture(nil, triggeredByShake: true))
precondition(value.capture(first, triggeredByShake: true))
value.name = "Prénom"
value.message = "Brouillon"
precondition(!value.shouldCaptureOnShake)
precondition(!value.capture(second, triggeredByShake: true))
precondition(value.armCapture())
precondition(!value.capture(second, triggeredByShake: false))
precondition(!value.capture(Data(repeating: 65, count: LAMReportDraft.maxCaptureBytes + 1), triggeredByShake: true))
precondition(value.isArmed)
precondition(value.capture(second, triggeredByShake: true))
precondition(value.captures == [first, second])
precondition(!value.isArmed && !value.armCapture() && value.isValid)
precondition(LAMReportDraft.bounded("éé", characters: 2, bytes: 3) == "é")
let encoded = try PropertyListEncoder().encode(value)
let roundTrip = try PropertyListDecoder().decode(LAMReportDraft.self, from: encoded)
precondition(roundTrip == value)
#if canImport(Darwin)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let disk = LAMReportDraftDisk(directory: directory)
let notYetWritten = try disk.read()
precondition(notYetWritten.isEmpty)
try disk.write(value)
let restored = try disk.read()
precondition(restored == value)
let excluded = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
precondition(excluded == true)
try disk.clear()
let erased = try disk.read()
precondition(erased.isEmpty)
try FileManager.default.removeItem(at: directory)
#endif
"""
        with tempfile.TemporaryDirectory() as tmp:
            case = Path(tmp) / "main.swift"
            case.write_text("import Foundation\n" + model + fixture)
            subprocess.run(["swift", str(case)], check=True, timeout=30)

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
