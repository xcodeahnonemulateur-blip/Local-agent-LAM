"""Verify the explicit local tool handoffs for items shared into LAM."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"


class SharedImportTests(unittest.TestCase):
    def test_inbox_is_checked_on_foreground_and_is_reviewed(self):
        chat = (ROOT / "Views/ChatScreenView.swift").read_text()
        self.assertIn("UIApplication.didBecomeActiveNotification", chat)
        self.assertIn("refreshShareInbox(offer: true)", chat)
        self.assertIn("LAMShareInbox.pendingItems()", chat)
        self.assertIn(".sheet(item: $presentedSharedItem", chat)
        self.assertIn("!viewModel.isShowingVoiceOrbModal", chat)
        self.assertIn("!LiveTranslationSession.shared.isActive", chat)

    def test_links_photos_movies_remain_under_explicit_control(self):
        chat = (ROOT / "Views/ChatScreenView.swift").read_text()
        panel = chat.split("private struct LocalAgentSharedImportPanel", 1)[1]
        movie = (ROOT / "Views/MotionDesignStudioView.swift").read_text()
        self.assertIn("VideoLinkSaverView.canReview", panel)
        self.assertIn("MotionDesignStudioView(initialMovie: attachment)", panel)
        self.assertIn("LocalVisionEngine.shared.extractTextAsync", panel)
        self.assertIn("allowModelDownload: false", panel)
        self.assertIn("result.engine.attribution", panel)
        self.assertIn("try LAMShareInbox.remove(item)", panel)
        self.assertIn("MotionLocalFiles.copyMovie(picked)", movie)
        self.assertNotIn("viewModel.sendMessage", panel)
        self.assertNotIn("URLSession", panel)


if __name__ == "__main__":
    unittest.main()
