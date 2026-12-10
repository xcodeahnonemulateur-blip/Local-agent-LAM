"""Source contract for Sarah Engine's iOS background installer."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
source = (APP / "ContentView.swift").read_text()
app = (APP / "SarahIAApp.swift").read_text()
mark = (APP / "SarahPackActivityAttributes.swift").read_text()
engine = source.split("final class SarahEnginePackInstaller", 1)[1]

class BackgroundModelDownload(unittest.TestCase):
    def test_ios_owns_the_transfer(self):
        for text in ("URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)",
                     "config.allowsCellularAccess = true", "config.isDiscretionary = false",
                     "config.sessionSendsLaunchEvents = true",
                     "task.countOfBytesClientExpectsToReceive = asset.size"):
            self.assertIn(text, engine)
        self.assertIn("handleEventsForBackgroundURLSession identifier: String", app)
        self.assertIn("SarahEnginePackInstaller.shared.handleBackgroundEvents", app)

    def test_cellular_is_eligible_for_user_requested_background_downloads(self):
        self.assertIn("config.allowsCellularAccess = true", engine)
        self.assertIn("config.allowsExpensiveNetworkAccess = true", engine)
        self.assertIn("request.allowsCellularAccess = true", engine)
        self.assertIn("NWPathMonitor()", engine)
        self.assertNotIn("requiredInterfaceType: .wifi", engine)
        self.assertIn("bool(forKey: intentKey)", engine)

    def test_notification_only_for_a_requested_verified_install(self):
        self.assertIn('content.title = SarahPackCopy.text("Fin de l’installation du moteur")', engine)
        self.assertIn('UNNotificationRequest(identifier: "SarahEngine.verified"', engine)
        verified = engine.split('status = SarahPackCopy.text("Sarah Engine installé")', 1)[1]
        self.assertIn("if !wasInstalled {\n                if wanted { notifyVerifiedModel() }", verified)

    def test_return_recovers_status_and_avoids_duplicate_downloads(self):
        self.assertIn("SarahEnginePackInstaller.shared.resumeAfterForegrounding()", app)
        resume = engine.split("func resumeAfterForegrounding()", 1)[1].split("private func refresh()", 1)[0]
        self.assertIn("restore()", resume)
        restore = engine.split("private func restore()", 1)[1].split("private func recoverCompletedDownloads()", 1)[0]
        self.assertIn("guard !reconciliationInFlight", restore)
        self.assertIn("network.getAllTasks", restore)
        self.assertIn("task.countOfBytesReceived", restore)
        self.assertIn("self.active[task.taskIdentifier] = task", restore)
        self.assertIn("task.state == .suspended", restore)
        self.assertIn("task.resume()", restore)
        self.assertIn("!self.cancelled", restore)
        start = engine.split("private func startMissing()", 1)[1].split("@MainActor func cancel()", 1)[0]
        self.assertIn("!active.values.contains", start)
        self.assertIn("bool(forKey: intentKey)", start)
        self.assertIn("downloadTask(withResumeData: resumeData)", start)
        self.assertNotIn("removeObject(forKey: key)", start)

    def test_network_failure_does_not_clear_requested_install(self):
        policy = source.split("private enum SarahPackRetry", 1)[1].split("final class SarahEnginePackInstaller", 1)[0]
        self.assertIn(".networkConnectionLost", policy)
        self.assertIn(".backgroundSessionWasDisconnected", policy)
        self.assertIn("if isInstalled || cancelled || !retryOnReturn", engine)
        recovery = engine.split("let next = SarahPackRetry.next", 1)[1].split("private func verifyStaged", 1)[0]
        self.assertIn("UserDefaults.standard.set(resume, forKey: key)", recovery)
        self.assertIn("retryOnReturn = true", recovery)
        self.assertIn("retriedFresh.insert(asset.name)", recovery)

    def test_zero_bytes_show_a_waiting_state_and_close_does_not_cancel(self):
        self.assertIn("taskIsWaitingForConnectivity", engine)
        self.assertIn("didResumeAtOffset fileOffset", engine)
        self.assertIn("waitingForNetwork.insert(task.taskIdentifier)", engine)
        self.assertIn('Button { dismiss() } label: { action(packText("Continuer en arrière-plan")', engine)
        self.assertIn('Button(packText("Annuler l’installation"), role: .destructive) { engine.cancel() }', engine)

    def test_activity_and_shared_installer_report_verified_completion(self):
        self.assertIn("isInstalled ? 100 : min(99", engine)
        self.assertIn("defer { publishDownloadPresentation() }", engine)
        self.assertIn("if !isInstalled && ((restoring && wanted)", engine)
        self.assertIn("SarahPackLiveProgress.shared.start", engine)
        self.assertIn("await activity.end(content", engine)
        self.assertIn("pushType: nil", engine)
        self.assertIn("SarahPackProgressMark(percent: percent, side: 88)", engine)
        self.assertIn("accessibilityReduceMotion", mark)
        self.assertIn("AppDelegate.consumeEngineProgressPresentation()", source)

    def test_center_dial_then_verified_full_icon(self):
        for part in ("SarahPackDial(", ".degrees(-90 + 360 * Double(fraction))",
                     "guard fraction > 0 else", "if fraction >= 1",
                     "Path(ellipseIn:", "clockwise: false", "Task.isCancelled",
                     "Task.sleep(nanoseconds: 110_000_000)", "? 0.73 : 0.29"):
            self.assertIn(part, mark)
        self.assertNotIn("mask(alignment: .bottom)", mark)

    def test_completes_ios_callback_after_staging_not_after_hashing(self):
        completion = engine.split("private func finishBackgroundEventsIfPossible()", 1)[1].split("func urlSessionDidFinishEvents", 1)[0]
        self.assertNotIn("verifying.isEmpty", completion)
        self.assertIn("backgroundCompletion = nil", completion)
        self.assertIn("moveItem(at: location, to: staging)", engine)
        self.assertIn("beginBackgroundTask(withName:", engine)
        self.assertIn("endBackgroundTask(lease)", engine)

    def test_recovers_staged_file_or_final_file_without_marker(self):
        self.assertIn("verifyStaged(asset, recoveredDestination: destination)", engine)
        self.assertIn("try Self.verify(recoveredDestination ?? staging, asset: asset)", engine)
        self.assertIn("try asset.sha.write(to: marker, atomically: true", engine)
        self.assertIn("digest == asset.sha", engine)
        self.assertIn("verificationError.code == 422", engine)

    def test_swift_download_retry_policy(self):
        frontend = os.environ.get("SWIFT_FRONTEND")
        swift = [frontend, "-interpret"] if frontend else [shutil.which("swift")]
        if not swift[0]:
            self.skipTest("Swift is not installed")
        policy = "private enum SarahPackRetry" + source.split("private enum SarahPackRetry", 1)[1].split("final class SarahEnginePackInstaller", 1)[0]
        cases = r'''
private func check(_ actual: SarahPackRetry.Next, _ expected: SarahPackRetry.Next, _ caseName: String) {
    precondition(actual == expected, caseName)
}
check(SarahPackRetry.next(resumed: true, alreadyRetried: false, status: 403, errorCode: nil), .freshURL, "expired redirect")
check(SarahPackRetry.next(resumed: true, alreadyRetried: false, status: 416, errorCode: nil), .freshURL, "rejected range")
check(SarahPackRetry.next(resumed: true, alreadyRetried: true, status: 403, errorCode: nil), .showError, "no retry loop")
check(SarahPackRetry.next(resumed: false, alreadyRetried: false, status: 403, errorCode: nil), .showError, "fresh forbidden")
check(SarahPackRetry.next(resumed: true, alreadyRetried: false, status: nil, errorCode: .badServerResponse), .freshURL, "broken checkpoint")
check(SarahPackRetry.next(resumed: false, alreadyRetried: false, status: nil, errorCode: .notConnectedToInternet), .onReturn, "Wi-Fi unavailable")
check(SarahPackRetry.next(resumed: true, alreadyRetried: false, status: nil, errorCode: .networkConnectionLost), .onReturn, "Wi-Fi interrupted")
check(SarahPackRetry.next(resumed: true, alreadyRetried: false, status: nil, errorCode: .cancelled), .onReturn, "system cancellation")
check(SarahPackRetry.next(resumed: true, alreadyRetried: false, status: nil, errorCode: .backgroundSessionWasDisconnected), .onReturn, "daemon reconnect")
precondition(SarahPackRetry.hasHTTPFailure(416) && !SarahPackRetry.hasHTTPFailure(206) && !SarahPackRetry.hasHTTPFailure(200))
print("10 Swift policy checks passed")
'''
        with tempfile.TemporaryDirectory() as working_dir:
            script = Path(working_dir) / "main.swift"
            script.write_text("import Foundation\n" + policy + cases, encoding="utf-8")
            subprocess.run([*swift, "-module-cache-path", str(script.parent / "cache"), str(script)], check=True)

if __name__ == "__main__":
    unittest.main()
