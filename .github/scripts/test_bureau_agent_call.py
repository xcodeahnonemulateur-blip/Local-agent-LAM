#!/usr/bin/env python3
"""Exercise the actual Foundation-only Agent Appel matcher using Swift."""
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
src = root / "SarahIA" / "SarahIA"
viewmodel = (src / "ViewModels" / "ChatViewModel.swift").read_text()
office = (src / "Views" / "BureauOvaleView.swift").read_text()
engine = (src / "Services" / "TranslationEngine.swift").read_text()
handler = viewmodel.split("private func handleBureauAgentCall(", 1)[1].split(
    "/// Génère le site uniquement", 1
)[0]
assert 'isShowingBureau &&' in handler
assert 'availability == nil && !isTyping && !isSpeaking' in handler
assert 'bureauYohanRequests' not in viewmodel
assert 'label("Yohan · Audio : " + shortText(answer, 145), on: sarah' in office
assert 'actor.isHidden = true' in office
assert '!availability.remotelyAvailable' in handler
assert 'Désolé, appelez-moi.' in handler
assert 'TranslationEngine.shared.parseTranslationIntent(input: payload)' in handler
assert 'BureauAgentChatLocal.translate(payload)' in handler
local = viewmodel.split("enum BureauAgentChatLocal {", 1)[1].split("/// ViewModel principal", 1)[0]
assert 'await engine.translateDetailed(' in local
assert 'allowModelDownload: false' in local
assert 'originalVoiceSession == self.voiceSessionGeneration' in handler
assert 'sourceAgent: .sarah, agentGreeting: result.spoken, targetAgent: .yohan' in handler
assert 'startVoiceConversation' not in handler and 'startListening' not in handler
assert 'startCapture' not in handler and 'openCamera' not in handler
assert '"he|fr|שלום": "Bonjour"' in engine
assert 'if !call.visitsSarah {' in office and 'yohan.position = home' in office
assert 'label(shortText(answer, 160), on: yohan' in office
print("Agent Appel source integration checks passed.")

swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift required for production matcher execution (source checks passed).")
parser = viewmodel.split("enum BureauAgentCallCommand {", 1)[1].split(
    "// MARK: - End BureauAgentCall parser", 1
)[0]
schedule = viewmodel.split("enum BureauOfficeDaySchedule {", 1)[1].split(
    "// MARK: - End Office day schedule", 1
)[0]
checks = r'''
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
calendar.firstWeekday = 2
calendar.minimumDaysInFirstWeek = 4
let origin = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
var eventWeeks: [String: Int] = [:]
var staff: Set<Int> = []
var reasons: Set<Int> = []
for offset in 0..<366 {
    let midday = calendar.date(byAdding: .day, value: offset, to: origin)!
    let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: midday)!
    let event = BureauOfficeDaySchedule.event(at: evening, calendar: calendar)
    precondition(event == BureauOfficeDaySchedule.event(at: evening, calendar: calendar))
    if let event {
        let week = "\(calendar.component(.yearForWeekOfYear, from: evening))-\(calendar.component(.weekOfYear, from: evening))"
        eventWeeks[week, default: 0] += 1
        staff.insert(event.staff.rawValue)
        reasons.insert(event.reason.rawValue)
        precondition(event.remotelyAvailable == (event.reason != .sick))
        if event.reason == .football {
            precondition(BureauOfficeDaySchedule.event(at: midday, calendar: calendar) == nil)
        }
    }
}
precondition(eventWeeks.values.allSatisfy { $0 == 1 })
precondition((20...30).contains(eventWeeks.count))
precondition(staff.count == 3 && reasons.count == 3)

precondition(BureauAgentCallCommand.startsYohanCall("Donne-moi Yoann, je veux qu’il me traduise un mot."))
precondition(BureauAgentCallCommand.startsYohanCall("Sarah, appelle Yohan."))
precondition(!BureauAgentCallCommand.startsYohanCall("Je ne veux pas que tu appelles Yoann."))
precondition(!BureauAgentCallCommand.startsYohanCall("Donne-moi Yoann, il paraît qu'il est absent."))
precondition(BureauAgentCallCommand.relayedWord("Dis-moi Sarah, tu peux dire à Yoann, ça veut dire quoi shalom ?") == "shalom")
precondition(BureauAgentCallCommand.relayedWord("Sarah, peux-tu dire à Yohan : que veut dire שלום ?") == "שלום")
precondition(BureauAgentCallCommand.relayedWord("Sarah, peux-tu appeler maman ?") == nil)
precondition(BureauAgentCallCommand.hebrewTransliteration("Chalom !") == "שלום")
precondition(BureauAgentCallCommand.isSimpleWord("שָׁלוֹם"))
precondition(BureauAgentCallCommand.isSimpleWord("shalom"))
precondition(!BureauAgentCallCommand.isSimpleWord("un autre sujet"))
precondition(BureauAgentCallCommand.cancelsCall("Annule l’appel !"))
print("Agent Appel production Swift matcher checks passed.")
'''
with tempfile.TemporaryDirectory() as work:
    file = Path(work) / "BureauAgentCallTest.swift"
    file.write_text("import Foundation\nenum BureauAgentCallCommand {" + parser + "\nenum BureauOfficeDaySchedule {" + schedule + checks)
    subprocess.run([swift, str(file)], check=True)
