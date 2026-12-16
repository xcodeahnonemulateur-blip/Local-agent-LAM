#!/usr/bin/env python3
"""Check that the welcome and offline shortcut reach both chat entry points."""
import pathlib
import shutil
import subprocess
import tempfile
import unittest

APP = pathlib.Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"


class QuickStartTests(unittest.TestCase):
    def test_instruction_and_prompt_are_empty_chat_only(self):
        for path, empty_check in [
            ("Views/MessageList.swift", "if messages.isEmpty {"),
            ("Views/LAMLegacyHomeView.swift", "if turns.isEmpty {"),
        ]:
            with self.subTest(path=path):
                source = (APP / path).read_text()
                self.assertIn("LAMChatWelcomeView(onAskAboutAgents:", source.split(empty_check, 1)[1])
        welcome = (APP / "Views/MessageList.swift").read_text().split("struct LAMChatWelcomeView", 1)[1]
        self.assertIn("@AppStorage(LAMShakeReportPreference.key)", welcome)
        self.assertIn("if shakeEnabled {", welcome)
        self.assertIn("Button(action: onAskAboutAgents)", welcome)

    def test_both_pipelines_answer_before_other_routing(self):
        cases = [
            ("ViewModels/ChatViewModel.swift", "if LAMChatQuickStart.answers(text) {",
             "agentID: AgentType.sarah.rawValue"),
            ("Views/LAMLegacyHomeView.swift", "if LAMChatQuickStart.answers(clean) {",
             "agentName: AgentType.sarah.displayName"),
        ]
        for path, shortcut, attribution in cases:
            with self.subTest(path=path):
                source = (APP / path).read_text()
                handler = source.split(shortcut, 1)[1].split("if sendCodingHandoffIfActive(", 1)[0]
                self.assertIn("LAMChatQuickStart.answer", handler)
                self.assertIn(attribution, handler)
                self.assertIn("return", handler)

    @unittest.skipUnless(shutil.which("swiftc"), "swiftc non disponible")
    def test_swift_matching_and_catalogue(self):
        fixture = r'''
import Foundation

for phrase in [
    "Qu’est-ce que tu sais faire ?",
    "Qu'est-ce que tu sais faire?",
    "  QU’EST‑CE QUE TU SAIS FAIRE ?  ",
    "Quest ce que tu sais faire",
    "Sarah, qu’est-ce que tu sais faire ?"
] {
    precondition(LAMChatQuickStart.answers(phrase), phrase)
}
for phrase in ["Qu’est-ce que tu veux faire ?", "Tu sais faire un site ?", "123 qu’est-ce que tu sais faire ?"] {
    precondition(!LAMChatQuickStart.answers(phrase), phrase)
}
let expectedNames = ["Sarah", "Nathan", "Raphaël", "Tom", "Yohan", "Ethel"]
precondition(AgentType.allCases.map(\.displayName) == expectedNames)
let answer = LAMChatQuickStart.answer
for name in expectedNames { precondition(answer.contains("• \(name) : ")) }
'''
        with tempfile.TemporaryDirectory() as work:
            folder = pathlib.Path(work)
            main = folder / "main.swift"
            tools = folder / "quick-start-tests"
            main.write_text(fixture)
            subprocess.run(["swiftc", str(APP / "Models/AgentType.swift"), str(main), "-o", str(tools)], check=True)
            subprocess.run([str(tools)], check=True)


if __name__ == "__main__":
    unittest.main()
