"""Source contract for LAM's native motion design pilot and entry points."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
APP = ROOT / "SarahIA"


class MotionDesignContract(unittest.TestCase):
    def test_native_video_and_voice(self):
        view = (APP / "Views/MotionDesignStudioView.swift").read_text()
        for marker in ("[.movie]", "startAccessingSecurityScopedResource", "AVMutableComposition",
                       "AVVideoCompositionCoreAnimationTool", "AVSpeechSynthesisVoice.speechVoices()",
                       "AVSpeechSynthesizer()", "session.outputFileType = .mp4", "ShareLink(item: output)"):
            self.assertIn(marker, view)
        self.assertNotIn("URLSession", view)
        self.assertNotIn("WebView", view)

    def test_links_and_agent_route(self):
        view = (APP / "Views/ChatScreenView.swift").read_text()
        settings = (APP / "Views/SettingsView.swift").read_text()
        model = (APP / "ViewModels/ChatViewModel.swift").read_text()
        project = (ROOT / "SarahIA.xcodeproj/project.pbxproj").read_text()
        self.assertIn('accessibilityIdentifier("lam.skills.motionDesign")', settings)
        self.assertIn("MotionDesignStudioView()", settings)
        self.assertIn("MotionDesignStudioView()", view)
        self.assertIn('"fais moi un motion design"', model)
        route = model.split("Self.isMotionDesignRequest(text)", 1)[1]
        self.assertIn("activeAgent = .esther", route)
        self.assertIn("self.isShowingMotionDesign = true", route)
        self.assertEqual(project.count("/* MotionDesignStudioView.swift in Sources */,"), 1)


if __name__ == "__main__":
    unittest.main()
