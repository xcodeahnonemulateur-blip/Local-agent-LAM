"""Source checks and an executable Swift fixture for Sarah's greeting regression."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
AI = (ROOT / "Services/AIService.swift").read_text()
ROUTER = (ROOT / "Services/MultiAgentCoordinator.swift").read_text()
CHAT = (ROOT / "ViewModels/ChatViewModel.swift").read_text()


class SarahGreeting(unittest.TestCase):
    def test_chat_reaches_sarah_greeting_before_model(self):
        self.assertIn("multiAgentCoordinator.routeAndProcess(query: text", CHAT)
        self.assertIn("case .sarah:\n            processWithSarah", ROUTER)
        self.assertIn("AIService.shared.processQuery(text)", ROUTER)
        start = AI.index("public func processQuery(")
        end = AI.index("public func generateLocalAssistantResponse(")
        body = AI[start:end]
        greeting = body.index("SarahChatPolicy.standaloneGreetingReply(to: trimmed)")
        self.assertLess(greeting, body.index("guard QwenLocalCodeRuntime.shared.isRuntimeLinked"))
        self.assertLess(greeting, body.index("generateLocalAssistantResponse(prompt: trimmed)"))
        reply_path = body[greeting:body.index("// Only genuine", greeting)]
        self.assertIn("recordExchange(userText: trimmed, assistantResponse: greeting)", reply_path)
        self.assertIn("completion(greeting)\n            return", reply_path)

    def test_only_exact_french_greetings_are_short_circuited(self):
        policy = AI.split("// SARAH_CHAT_POLICY_BEGIN", 1)[1]
        helper = policy.split("static func standaloneGreetingReply", 1)[1].split(
            "static func isExplicitCodingRequest", 1
        )[0]
        self.assertIn('case "yo", "salut", "bonjour", "coucou", "bonsoir":', helper)
        self.assertIn("trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))", helper)
        self.assertNotIn("hasPrefix", helper)
        self.assertNotIn("contains(", helper)
        self.assertIn("Je suis Sarah.", helper)
        self.assertIn("default:\n            return nil", helper)

    @unittest.skipUnless(shutil.which("swift"), "Swift n’est pas installé")
    def test_extracted_swift_policy(self):
        policy = AI.split("// SARAH_CHAT_POLICY_BEGIN", 1)[1].split("// SARAH_CHAT_POLICY_END", 1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            fixture = Path(tmp) / "Greeting.swift"
            fixture.write_text("import Foundation\n" + policy + r"""
for input in ["Yo", "  YO ! ", "« Bonjour ! »", "salut", "coucou", "bonsoir"] {
    precondition(SarahChatPolicy.standaloneGreetingReply(to: input)?.contains("Je suis Sarah.") == true)
}
for input in ["Yo, traduis ça", "Bonjour Sarah, quelle heure est-il ?", "yoyo", "שלום", "hello", "", " ! "] {
    precondition(SarahChatPolicy.standaloneGreetingReply(to: input) == nil)
}
""")
            subprocess.run(["swift", str(fixture)], check=True, timeout=60)


if __name__ == "__main__":
    unittest.main()
