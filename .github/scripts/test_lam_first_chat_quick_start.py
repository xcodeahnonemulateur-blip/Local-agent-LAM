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
        self.assertIn("Pour découvrir tout ce que tu peux faire dans LAM, demande-moi :", welcome)
        self.assertIn("@AppStorage(LAMChatQuickStart.pickerResolvedKey)", welcome)
        self.assertIn("if !guideResolved {", welcome)
        self.assertIn('Label("Sarah", systemImage:', welcome)
        yes, no = welcome.split('.accessibilityIdentifier("lam.chat.agent-help")', 1)
        self.assertIn("guideResolved = true", yes)
        self.assertIn("onAskAboutAgents()", yes)
        self.assertIn("guideResolved = true", no)
        self.assertIn('.accessibilityIdentifier("lam.chat.agent-help.skip")', no)
        self.assertNotIn("onAskAboutAgents()", no)
        self.assertIn("minHeight: 48", no)

    def test_both_pipelines_answer_before_other_routing(self):
        cases = [
            ("ViewModels/ChatViewModel.swift", "if LAMChatQuickStart.answers(text) {",
             "agentID: AgentType.sarah.rawValue", "LAMChatQuickStart.answer"),
            ("Views/LAMLegacyHomeView.swift", "if LAMChatQuickStart.answers(clean) {",
             "agentName: AgentType.sarah.displayName", "LAMChatQuickStart.guide(lightweight: true)"),
        ]
        for path, shortcut, attribution, response in cases:
            with self.subTest(path=path):
                source = (APP / path).read_text()
                handler = source.split(shortcut, 1)[1].split("if sendCodingHandoffIfActive(", 1)[0]
                self.assertIn(response, handler)
                self.assertIn("LAMChatQuickStart.markPickerResolved()", handler)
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
let suite = "lam.quickStart.fixture." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
precondition(!defaults.bool(forKey: LAMChatQuickStart.pickerResolvedKey))
LAMChatQuickStart.markPickerResolved(in: defaults)
precondition(UserDefaults(suiteName: suite)!.bool(forKey: LAMChatQuickStart.pickerResolvedKey))
defaults.removePersistentDomain(forName: suite)
let answer = LAMChatQuickStart.answer
precondition(LAMModules.enabled(LAMModules.visionKey, in: defaults))
precondition(LAMModules.enabled(LAMModules.pianoKey, in: defaults))
defaults.set(false, forKey: LAMModules.visionKey)
precondition(!LAMModules.enabled(LAMModules.visionKey, in: defaults))
precondition(LAMModules.enabled(LAMModules.pianoKey, in: defaults))
defaults.removePersistentDomain(forName: suite)
let original = UserDefaults.standard.object(forKey: LAMModules.pianoKey)
UserDefaults.standard.set(false, forKey: LAMModules.pianoKey)
precondition(!LAMChatQuickStart.answer.contains("Piano Live"))
precondition(!LAMChatQuickStart.guide(lightweight: true).contains("MIDI"))
UserDefaults.standard.set(original, forKey: LAMModules.pianoKey)
for name in expectedNames { precondition(answer.contains("• \(name) : ")) }
precondition(answer.contains("Les agents") && answer.contains("Dans l’app"))
precondition(answer.contains("Translate Live") && answer.contains("clavier Bluetooth MIDI"))
precondition(answer.contains("Envoyer"))
precondition(answer.contains("importe ta propre vidéo"))
precondition(!LAMChatQuickStart.guide(lightweight: true).contains("importe ta propre vidéo"))
precondition(LAMChatQuickStart.guide(lightweight: true).contains("Translate Live"))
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
