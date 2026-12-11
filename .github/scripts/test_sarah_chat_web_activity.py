"""Contract checks for the native card, no live request and no Xcode needed."""
import re
import unittest
from pathlib import Path

src = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
model = (src / "Models/Message.swift").read_text()
net = (src / "Services/WebSearchService.swift").read_text()
vm = (src / "ViewModels/ChatViewModel.swift").read_text()
legacy = (src / "Views/LAMLegacyHomeView.swift").read_text()
rows = (src / "Views/MessageList.swift").read_text()
bubble = (src / "Views/ChatBubbleView.swift").read_text()
pattern = re.search(r'let pattern = #"(.*?)"#', model).group(1)

class Card(unittest.TestCase):
    def test_explicit_intents_only(self):
        for phrase, want in [("Recherche sur Internet : horaires du Louvre", "horaires du Louvre"),
                             ("Sarah, cherche-moi sur le web La Défense", "La Défense"),
                             ("Search the web Claude Monet", "Claude Monet"),
                             ("recherche sur Internet", "")]:
            self.assertEqual(re.sub(pattern, "", phrase).strip(), want)
            self.assertIsNotNone(re.match(pattern, phrase))
        for phrase in ["Explique la recherche sur Internet", "Crée un site Internet", "Recherche interne"]:
            self.assertIsNone(re.match(pattern, phrase))
    def test_card_has_real_states(self):
        job = net.split("func activity(for query:", 1)[1].split("// MARK:", 1)[0]
        for word in ("phase: .offline", "phase: .failed", ".noResults : .results", "fetchDuckDuckGo", "publicLink"):
            self.assertIn(word, job)
        self.assertNotIn("openBrowser", job)
        self.assertIn('target.queryItems', net)
        self.assertIn('pieces.scheme?.lowercased() == "https"', model)
    def test_chat_keeps_activity_in_the_original_conversation(self):
        self.assertIn('self.textRequestID == request, self.currentConversationId == conversation', vm)
        self.assertIn('pendingWebActivity = WebSearchService.shared.pendingChatActivity(query: query)', vm)
        self.assertIn('webActivity: result', vm)
        self.assertIn('let activity = pendingWebActivity', rows)
        self.assertIn('Message(id: id,', rows)
        self.assertIn('Message(id: request,', vm)
        self.assertIn('let webActivity = message.webActivity', bubble)
    def test_legacy_reuses_same_card_and_persists_results(self):
        self.assertIn('SarahWebActivityCard(activity:', legacy)
        self.assertIn('legacyLiveWebID == turn.id', legacy)
        self.assertIn('guard activeTurn == turn.id', legacy)
        self.assertIn('turns[turnIndex].webActivity = webActivity', legacy)
        self.assertIn('public var webActivity: SarahWebActivity?', model)
    def test_native_preview_does_not_open_network_until_tapped(self):
        view = net.split('struct SarahWebActivityCard:', 1)[1]
        self.assertIn('SarahSearchWebPreview(url: url, state: $pageState)', view)
        self.assertIn('.websiteDataStore = .nonPersistent()', view)
        self.assertIn('action.navigationType == .linkActivated', view)
        self.assertIn('action.request.httpMethod == "GET"', view)
        self.assertNotIn('evaluateJavaScript', view)
        self.assertNotIn('takeSnapshot', view)
        self.assertIn('Text(verbatim: result.snippet)', view)
        self.assertEqual(view.count('Button { WebSearchService.shared.openBrowser(url: url) }'), 2)

if __name__ == "__main__":
    unittest.main()
