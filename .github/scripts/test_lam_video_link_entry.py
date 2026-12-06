"""Source contract for LAM's native video link review and Photos entry."""
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"


class VideoLinkEntryContract(unittest.TestCase):
    def test_chat_link_stays_out_of_history(self):
        model = (APP / "ViewModels/ChatViewModel.swift").read_text()
        body = model.split("private func sendMessage(_ explicitText: String?, isSpokenInput: Bool)", 1)[1]
        review = body.index("videoLinkForReview(text)")
        self.assertLess(review, body.index("aiService.syncHistoryFromMessages"))
        self.assertIn("videoLinkDraft = VideoLinkDraft(link: link)", body[review:body.index("aiService")])
        self.assertIn("return", body[review:body.index("aiService")])
        self.assertIn("source.user == nil, source.password == nil, source.port == nil", model)

    def test_sheet_target_and_add_only_usage(self):
        chat = (APP / "Views/ChatScreenView.swift").read_text()
        settings = (APP / "Views/SettingsView.swift").read_text()
        project = (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text()
        self.assertIn("VideoLinkSaverView(initialLink: draft.link)", chat)
        self.assertIn('accessibilityIdentifier("lam.skills.videoSaver")', settings)
        self.assertEqual(project.count("/* VideoLinkSaverView.swift in Sources */,"), 1)
        info = plistlib.loads((APP / "Info.plist").read_bytes())
        self.assertIn("NSPhotoLibraryAddUsageDescription", info)


if __name__ == "__main__":
    unittest.main()
