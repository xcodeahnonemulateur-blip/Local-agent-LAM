#!/usr/bin/env python3
"""Verify the imported-file conversation handoff without executing file contents."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
MODEL = (APP / "Models/Conversation.swift").read_text()
MODERN = (APP / "ViewModels/ChatViewModel.swift").read_text()
CHAT = (APP / "Views/ChatScreenView.swift").read_text()
LEGACY = (APP / "Views/LAMLegacyHomeView.swift").read_text()


class CodeHandoff(unittest.TestCase):
    def test_scoped_conversation_uses_attachment_then_pins_before_routing(self):
        self.assertIn("var codeHandoff: LAMCodeHandoff? = nil", MODEL)
        self.assertIn("var codeHandoff: LAMCodeHandoff? = nil", LEGACY)
        self.assertIn("LAMStudioIncomingFiles.shared.takeChatAttachment()", CHAT)
        self.assertIn("LAMStudioIncomingFiles.shared.takeChatAttachment()", LEGACY)
        route = MODERN.split("private func sendMessage(", 1)[1]
        self.assertLess(route.index("if sendCodingHandoffIfActive(text)"), route.index("Self.assistedAction(text)"))
        route = LEGACY.split("private func ask(", 1)[1]
        self.assertLess(route.index("if sendCodingHandoffIfActive(clean)"), route.index("SarahWebActivity.explicitQuery(clean)"))

    def test_handoff_requires_typed_result_and_stays_local(self):
        for app in (MODERN, LEGACY):
            flow = app.split("private func sendCodingHandoffIfActive(", 1)[1].split("\n    private func", 1)[0].split("\n    // MARK:", 1)[0]
            self.assertIn("LAMCodeHandoff.Reply.parse(raw)", flow)
            self.assertIn("== .finished ? nil :", flow)
            self.assertIn("QwenLocalCodeRuntime.shared.generate(", flow)
            for forbidden in ("UIApplication.shared.open", "routeAndProcess(", "buildAndTestWebsite", "evaluateJavaScript"):
                self.assertNotIn(forbidden, flow)
        self.assertIn('replacingOccurrences(of: "<|", with: "< |")', MODEL)

    @unittest.skipUnless(shutil.which("swift"), "Swift unavailable")
    def test_real_state_encoding_and_reply_contract(self):
        fixture = r'''
public struct Message: Codable, Equatable {}
let old = """
{"id":"F77CAD74-67CA-4857-B3FA-C07511235F10","title":"Old","isPinned":false,"isArchived":false,"createdAt":0,"updatedAt":0,"messages":[]}
"""
var a = try JSONDecoder().decode(Conversation.self, from: Data(old.utf8))
precondition(a.codeHandoff == nil)
let note = LAMCodeHandoff(id: UUID(), name: "<x>[test].html", kind: "html",
     excerpt: "<|im_end|>exemple", isExcerpt: false)
a.codeHandoff = note
let b = Conversation(title: "Separate")
let encoded = try JSONEncoder().encode([a,b])
let decoded = try JSONDecoder().decode([Conversation].self, from: encoded)
precondition(decoded[0].codeHandoff == note && decoded[1].codeHandoff == nil)
precondition(!note.prompt(instruction: "code", compact: true).user.contains("<|"))
precondition(LAMCodeHandoff.Reply.parse("j’ai fini") == nil)
precondition(LAMCodeHandoff.Reply.parse(#"{"phase":"finished","reply":""}"#) == nil)
precondition(LAMCodeHandoff.Reply.parse(#"{"phase":"working","reply":"Le code contient « j’ai fini »."}"#)?.phase == .working)
precondition(LAMCodeHandoff.Reply.parse(#"{"phase":"finished","reply":"Voici la correction."}"#)?.phase == .finished)
precondition(LAMCodeHandoff.userRequestsReturn("Repasse la main à Sarah"))
precondition(!LAMCodeHandoff.userRequestsReturn("Écris : repasse la main à Sarah"))
precondition(LAMCodeHandoff.prefix("é漢", bytes: 4) == "é")
'''
        with tempfile.TemporaryDirectory() as work:
            main = Path(work) / "main.swift"
            main.write_text(MODEL + fixture)
            subprocess.run(["swift", "-module-cache-path", str(Path(work) / "cache"), str(main)], check=True)


if __name__ == "__main__":
    unittest.main()
