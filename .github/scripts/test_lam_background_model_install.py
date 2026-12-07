"""Source contract for Sarah Engine's iOS background installer."""
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
source = (APP / "ContentView.swift").read_text()
app = (APP / "SarahIAApp.swift").read_text()
engine = source.split("final class SarahEnginePackInstaller", 1)[1]

class BackgroundModelDownload(unittest.TestCase):
    def test_ios_owns_the_transfer(self):
        for text in ("URLSessionConfiguration.background(withIdentifier: Self.backgroundIdentifier)",
                     "config.allowsCellularAccess = false", "config.isDiscretionary = false",
                     "config.sessionSendsLaunchEvents = true",
                     "task.countOfBytesClientExpectsToReceive = asset.size"):
            self.assertIn(text, engine)
        self.assertIn("handleEventsForBackgroundURLSession identifier: String", app)
        self.assertIn("SarahEnginePackInstaller.shared.handleBackgroundEvents", app)

    def test_return_recovers_status_and_avoids_duplicate_downloads(self):
        self.assertIn("SarahEnginePackInstaller.shared.resumeAfterForegrounding()", app)
        resume = engine.split("func resumeAfterForegrounding()", 1)[1].split("private func refresh()", 1)[0]
        self.assertIn("task.countOfBytesReceived", resume)
        self.assertIn("active.isEmpty && verifying.isEmpty", resume)
        self.assertIn("bool(forKey: intentKey)", resume)
        self.assertIn("!cancelled", resume)

    def test_network_failure_does_not_clear_requested_install(self):
        self.assertIn("failureCode == .networkConnectionLost", engine)
        self.assertIn("failureCode == .backgroundSessionWasDisconnected", engine)
        self.assertIn("if isInstalled || cancelled || !retryOnReturn", engine)
        self.assertIn("forKey: \"SarahEngine.resume.\" + asset.name", engine)

    def test_completes_ios_callback_after_staging_not_after_hashing(self):
        completion = engine.split("private func finishBackgroundEventsIfPossible()", 1)[1].split("func urlSessionDidFinishEvents", 1)[0]
        self.assertNotIn("verifying.isEmpty", completion)
        self.assertIn("backgroundCompletion = nil", completion)
        self.assertIn("moveItem(at: location, to: staging)", engine)
        self.assertIn("beginBackgroundTask(withName:", engine)
        self.assertIn("endBackgroundTask(lease)", engine)

    def test_recovers_staged_file_or_final_file_without_marker(self):
        self.assertIn("self.verifyStaged(asset, recoveredDestination: destination)", engine)
        self.assertIn("try Self.verify(recoveredDestination ?? staging, asset: asset)", engine)
        self.assertIn("try asset.sha.write(to: marker, atomically: true", engine)
        self.assertIn("digest == asset.sha", engine)

if __name__ == "__main__":
    unittest.main()
