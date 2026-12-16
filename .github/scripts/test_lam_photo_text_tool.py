"""Source contracts for the local photo text entry and result. Native QA separate."""
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
CHAT = (APP / "Views/ChatScreenView.swift").read_text()
LEGACY = (APP / "Views/LAMLegacyHomeView.swift").read_text()
BAR = (APP / "Views/MessageBar.swift").read_text()
VISION = (APP / "Services/LocalVisionEngine.swift").read_text()


class PhotoTextContracts(unittest.TestCase):
    def test_modern_and_legacy_chat_open_the_same_tool(self):
        for screen in (CHAT, LEGACY):
            self.assertIn("onOpenPhotoText: {", screen)
            self.assertIn("{ LAMPhotoTextTool() }", screen)
        self.assertIn('if let onOpenPhotoText {', BAR)
        self.assertIn('accessibilityIdentifier("lam.photo-text.open")', BAR)
        self.assertIn("@available(iOS 15.0, *)\nstruct LAMPhotoTextTool:", CHAT)
        self.assertIn("offersAttachments: false", LEGACY)

    def test_both_image_sources_are_user_selected_and_local(self):
        tool = CHAT.split("struct LAMPhotoTextTool:", 1)[1].split("// MARK: - Native desktop Agent Chat", 1)[0]
        self.assertIn("LAMCameraAvailability.problem()", tool)
        self.assertIn("LAMCameraPicker", tool)
        self.assertIn("PHPickerViewController", tool)
        self.assertIn("config.selectionLimit = 1", tool)
        self.assertIn("CGImageSourceCreateThumbnailAtIndex", tool)
        self.assertIn('kCGImageSourceCreateThumbnailWithTransform', tool)
        self.assertIn('kCGImageSourceThumbnailMaxPixelSize', tool)
        self.assertNotIn("URLSession", tool)
        self.assertNotIn("appendVisionAnalysis", tool)

    def test_only_explicit_copy_writes_read_text_to_local_pasteboard(self):
        tool = CHAT.split("struct LAMPhotoTextTool:", 1)[1].split("// MARK: - Native desktop Agent Chat", 1)[0]
        self.assertEqual(tool.count("UIPasteboard"), 1)
        self.assertIn("case let .read(text):", tool)
        self.assertIn("[[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true]", tool)
        self.assertIn("Copier le texte", tool)

    def test_ocr_preserves_lines_and_never_uses_qr_or_network(self):
        engine = VISION.split("func recognizePhotoText(", 1)[1].split("private static func photoTextRaster", 1)[0]
        self.assertIn("visionQueue.async", engine)
        self.assertIn("VNRecognizeTextRequest()", engine)
        self.assertIn('.joined(separator: "\\n")', engine)
        self.assertIn("finish(.busy)", engine)
        self.assertNotIn("VNDetectBarcodesRequest", engine)
        self.assertNotIn("URLSession", engine)
        self.assertIn("revision: request.revision", VISION)
        self.assertIn("supported.first", VISION)


if __name__ == "__main__":
    unittest.main()
