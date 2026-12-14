"""The app no longer saves remote video by URL; local dubbing remains available."""
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"


class NoRemoteVideoTests(unittest.TestCase):
    def test_downloader_and_entries_are_removed(self):
        for file in ("Views/SettingsView.swift", "Views/ChatScreenView.swift", "ViewModels/ChatViewModel.swift"):
            source = (APP / file).read_text()
            for removed in ("VideoLinkSaverView", "videoLinkDraft", "videoLinkForReview", "showsVideoSaver", "lam.skills.videoSaver"):
                self.assertNotIn(removed, source, file)
        self.assertFalse((APP / "Views/VideoLinkSaverView.swift").exists())
        self.assertNotIn("VideoLinkSaverView", (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text())
        info = plistlib.loads((APP / "Info.plist").read_bytes())
        self.assertNotIn("NSPhotoLibraryAddUsageDescription", info)
        self.assertIn("NSPhotoLibraryUsageDescription", info)

    def test_dubbing_still_imports_local_video_and_exports(self):
        studio = (APP / "Views/MotionDesignStudioView.swift").read_text()
        self.assertIn(".fileImporter(", studio)
        self.assertIn("MotionDesignExporter.renderDub", studio)
        self.assertIn('Button("Exporter la vidéo doublée")', studio)
        self.assertIn("MotionDesignStudioView()", (APP / "Views/ChatScreenView.swift").read_text())
        self.assertIn("MotionDesignStudioView()", (APP / "Views/SettingsView.swift").read_text())


if __name__ == "__main__":
    unittest.main()
