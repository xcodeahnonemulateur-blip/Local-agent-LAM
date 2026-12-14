#!/usr/bin/env python3
"""Check file associations, inert HTML preview and editable SVG domain logic."""
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
IOS = ROOT / "SarahIA" / "SarahIA"
STUDIO = (IOS / "Views/LAMAppStudioView.swift").read_text()
SCENE = (IOS / "SarahIAApp.swift").read_text()
with (IOS / "Info.plist").open("rb") as stream:
    PLIST = plistlib.load(stream)

class StudioFileExchange(unittest.TestCase):
    def test_native_document_association_and_both_shells(self):
        declarations = {entry["UTTypeIdentifier"]: entry for entry in PLIST["UTExportedTypeDeclarations"]}
        kind = declarations["com.localagentllm.studio.project"]
        self.assertIn("public.json", kind["UTTypeConformsTo"])
        self.assertEqual(["lamstudio"], kind["UTTypeTagSpecification"]["public.filename-extension"])
        types = {x["LSItemContentTypes"][0]: x for x in PLIST["CFBundleDocumentTypes"]}
        self.assertEqual(types["public.html"]["CFBundleTypeRole"], "Viewer")
        self.assertTrue(PLIST["LSSupportsOpeningDocumentsInPlace"])
        self.assertIn("LAMStudioIncomingFiles.shared.offer(url)", SCENE)
        self.assertEqual(SCENE.count("LAMStudioIncomingHost(content:"), 2)

    def test_shared_parser_separates_untrusted_html_and_pins_only_on_choice(self):
        incoming = STUDIO.split("struct LAMStudioIncomingHost", 1)[1]
        for forbidden in ("WKWebView", "WebView", "URLSession", "loadHTMLString", "Link("):
            self.assertNotIn(forbidden, incoming)
        self.assertIn("Text(verbatim: text)", incoming)
        self.assertIn("case .html(let text, _, _):", incoming)
        self.assertNotIn("sourceExcerpt", incoming)
        self.assertIn("LAMStudioFileRules.excerpt(utf8)", STUDIO)
        self.assertIn("case .html(_, let excerpt, let isExcerpt):", STUDIO)
        self.assertIn("LAMAppStudioView.isValidImport(project)", STUDIO)
        self.assertIn("try reader.read(upToCount: limit + 1)", STUDIO)
        self.assertIn("func takeChatAttachment()", STUDIO)
        self.assertIn("guard let item = current", STUDIO)
        self.assertIn("NotificationCenter.default.post(name: .lamStudioChatAttachmentQueued", STUDIO)

    def test_incoming_command_preview_and_svg_logic(self):
        frontend = os.environ.get("SWIFT_FRONTEND")
        swift = frontend or shutil.which("swift")
        if not swift:
            self.skipTest("portable Swift is not installed")
        model = STUDIO.split("private struct StudioProject:", 1)[1].split("private struct StudioJSONDocument", 1)[0]
        domain = STUDIO.split("private enum LAMStudioFileRules", 1)[1].split("struct LAMStudioChatAttachment", 1)[0]
        cases = r'''
func verify() {
    let html = #"""
    <html><head><meta http-equiv=refresh content="0;url=https://example.com"></head>
    <h1>Bonjour &amp; salut</h1><p>Texte &#233;crit et &#x1F600;</p>
    <script>alert("secret");</script><style>@import url(https://secret.net);</style>
    <img src=file:///secret><a href=https://hidden.example>Mon lien</a>
    <svg><script>hidden</script></svg><p>&lt;script&gt;visible&lt;/script&gt;</p>
    </html>
    """#
    let (source, wasTruncated) = LAMStudioFileRules.excerpt(html)
    precondition(!wasTruncated && source.contains("<script>alert") && source.contains("<img src=file:"))
    let rendered = LAMStudioFileRules.textFromHTML(html)
    precondition(rendered.contains("# Bonjour & salut") && rendered.contains("écrit et 😀"))
    precondition(rendered.contains("Mon lien") && rendered.contains("<script>visible</script>"))
    precondition(!rendered.contains("secret") && !rendered.contains("https://"))
    precondition(LAMStudioFileRules.command("« Ouvrir dans l’aperçu »") == "preview")
    precondition(LAMStudioFileRules.command("Ouvrir dans le chat !") == "chat")
    precondition(LAMStudioFileRules.command("Ne pas ouvrir dans le chat") == nil)
    let (excerpt, isExcerpt) = LAMStudioFileRules.excerpt(String(repeating: "😀é", count: 3000))
    precondition(isExcerpt && excerpt.utf8.count <= 8192 && !excerpt.contains("�"))
    var board = StudioScreen(); board.name = "L’écran <démo>"
    var text = StudioLayer(kind: .text); text.text = "A & B <script>alert(1)</script>"
    var button = StudioLayer(kind: .button); button.to = "dont-export-interactions"
    var rect = StudioLayer(kind: .rect); rect.imageJPEG = Data([0xff, 0xd8, 0x11])
    var shape = StudioLayer(kind: .circle); shape.color = "url(https://unsafe.example)"
    board.elements = [text, button, rect, shape]
    let svg = String(decoding: StudioSVG.encode(board), as: UTF8.self)
    precondition(svg.contains("<rect") && svg.contains("<ellipse") && svg.contains("<text") && svg.contains("<tspan"))
    precondition(svg.contains("A &amp; B &lt;script&gt;") && svg.contains("data:image/jpeg;base64,"))
    precondition(!svg.contains("<script>") && !svg.contains("unsafe.example") && !svg.contains(button.to))
}
verify()
print("Studio file round-trip checks passed")
'''
        with tempfile.TemporaryDirectory() as working_dir:
            script = Path(working_dir) / "main.swift"
            script.write_text(
                "import Foundation\nprivate struct StudioProject:" + model +
                "\nprivate enum LAMStudioFileRules" + domain + cases, encoding="utf-8"
            )
            subprocess.run([swift] + (["-interpret"] if frontend else []) + [
                "-module-cache-path", str(script.parent / "cache"), str(script)
            ], check=True)

if __name__ == "__main__":
    unittest.main()
