#!/usr/bin/env python3
"""Exercise Vision's point-translation intent before dispatching to Agent Appel."""
from pathlib import Path
import json
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
viewmodel = (root / "ViewModels" / "ChatViewModel.swift").read_text()
coordinator = (root / "Services" / "SarahActionCoordinator.swift").read_text()
send = viewmodel.split("private func sendMessage(", 1)[1]
handler = viewmodel.split("private func handleBureauAgentCall(", 1)[1].split(
    "func bureauAgentChatVoiceToken", 1
)[0]

assert "self.sendMessage(cleaned, isSpokenInput: true)" in viewmodel
assert "sendMessage(explicitText, isSpokenInput: false)" in viewmodel
assert "let canRoutePointTranslation = isShowingBureau" in send
assert "pointTranslation == nil && chatPointTranslation?.word == nil && !opensWebsite" in send
assert send.index("LiveTranslationCommand.isActivationRequest(text)") < send.index("translatePointInChat(word, request:")
assert send.index("translatePointInChat(word, request:") < send.index("multiAgentCoordinator.routeAndProcess(query:")
direct = viewmodel.split("private func translatePointInChat", 1)[1].split("private func handleBureauAgentCall", 1)[0]
assert "agentID: AgentType.yohan.rawValue" in direct
assert "as: .yohan, token: voiceToken" in direct
assert "self.currentConversationId == conversation" in direct
assert "startVoiceConversation" not in direct and "startListening" not in direct
legacy = (root / "Views" / "LAMLegacyHomeView.swift").read_text().split("private func ask(_ typed: String", 1)[1]
assert legacy.index("BureauAgentCallCommand.pointTranslation(clean)") < legacy.index("guard let model else")
assert 'agentName: "Yohan"' in legacy
assert send.index("LiveTranslationCommand.isActivationRequest(text)") < send.index("handleBureauAgentCall(text,")
assert "if !opensWebsite, handleBureauAgentCall(text," in send
website_route = send.split("if opensWebsite {", 1)[1].split("\n        }", 1)[0]
assert website_route.index("bureauAgentCall = nil") < website_route.index("bureauWebsiteRequest =")
assert website_route.index("websiteBuildRequest =") < website_route.index("bureauWebsiteRequest =")
assert "pendingCall?.conversationID == conversationID" in handler
assert "pendingCall?.stage == .awaitingWord" in handler
assert "preferredTarget: chosenTarget" in handler
assert "payload, preferredTarget: preferredTarget, preferredSource: pointTranslation?.source?.rawValue" in handler
assert "agentID: AgentType.yohan.rawValue" in handler
assert "originalVoiceSession == self.voiceSessionGeneration" in handler
assert "!self.isVoiceMicrophoneMuted" in handler
assert "startVoiceConversation" not in handler and "startListening" not in handler
print("Vision point translation: route, target memory and microphone source guards passed.")

parser_cases = [
    ("traduis en hébreu", "he", None),
    ("Sarah, traduis-moi en hébreu, s’il te plaît !", "he", None),
    ("traduis, vas-y", None, None),
    ("ça veut dire quoi ce mot ?", None, None),
    ("je veux traduire en français", "fr", None),
    ("Traduis le mot école en hébreu.", "he", "école"),
    ("Traduis en hébreu « merci beaucoup »", "he", "merci beaucoup"),
    ("Ça veut dire quoi שלום ?", None, "שלום"),
    ("Que veut dire le mot shalom ?", None, "shalom"),
    ("je veux que tu me dis comment on dit bonjour en français en hébreu", "he", "bonjour"),
    ("Sarah, tu peux me dire comment dit-on bonjour en hébreu ?", "he", "bonjour"),
    ("Comment dire \"good morning\" en anglais vers français ?", "fr", "good morning"),
]
not_point_cases = [
    "Translate Live", "Active la traduction en direct", "Ne traduis pas en hébreu",
    "Je me demande si je veux traduire en hébreu", "Raphaël, crée un site en hébreu",
    "Traduis cette page Internet entièrement en hébreu", "Ça veut dire quoi ce qu’il dit ?",
    "La citation est « traduis en hébreu ».",
]
swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift required for production matcher execution (source checks passed).")
parser = viewmodel.split("enum BureauAgentCallCommand {", 1)[1].split(
    "// MARK: - End BureauAgentCall parser", 1
)[0]
live = coordinator.split("public enum LiveTranslationCommand {", 1)[1].split(
    "// ============================================================================", 1
)[0]
body = "import Foundation\nenum BureauAgentCallCommand {" + parser
body += "\npublic enum LiveTranslationCommand {" + live + "\n"

def swift_string(s):
    return json.dumps(s, ensure_ascii=False) if s is not None else "nil"

for phrase, target, word in parser_cases:
    body += (
        "do { let actual = BureauAgentCallCommand.pointTranslation(" + swift_string(phrase) + "); "
        "precondition(actual != nil && actual?.target?.rawValue == " + swift_string(target) +
        " && actual?.word == " + swift_string(word) + ") }\n"
    )
for phrase in not_point_cases:
    body += f"precondition(BureauAgentCallCommand.pointTranslation({swift_string(phrase)}) == nil)\n"
body += '''
precondition(LiveTranslationCommand.isActivationRequest("Active la traduction en direct"))
precondition(LiveTranslationCommand.isActivationRequest("Translate Live"))
precondition(LiveTranslationCommand.isSpokenFrenchActivationRequest("Je veux traduire en français"))
precondition(BureauAgentCallCommand.pointTranslation("comment on dit bonjour en français en hébreu")?.source == .french)
precondition(BureauAgentCallCommand.startsYohanCall("Sarah, appelle Yohan"))
precondition(BureauAgentCallCommand.pointWord("« merci beaucoup »") == "merci beaucoup")
precondition(BureauAgentCallCommand.pointWord("Crée un site") == nil)
print("Vision point translation: Swift matcher checks passed.")
'''
with tempfile.TemporaryDirectory() as work:
    test = Path(work) / "point_translation.swift"
    test.write_text(body)
    subprocess.run([swift, str(test)], check=True)
