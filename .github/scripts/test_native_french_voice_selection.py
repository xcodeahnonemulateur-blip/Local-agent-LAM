#!/usr/bin/env python3
"""Source-level guardrails for native French voice selection; device playback is manual."""
from pathlib import Path

root = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
manager = (root / "Services" / "MultiAgentVoiceManager.swift").read_text()
settings = (root / "Views" / "SettingsView.swift").read_text()
legacy = (root / "Services" / "SpeechManager.swift").read_text()

assert "AVSpeechSynthesisVoice.speechVoices()" in manager
assert "VoiceListDidChange" in manager and "AVSpeechSynthesizer.availableVoicesDidChangeNotification" in manager
assert 'agent == .sarah ? "fr-CA" : "fr-FR"' in manager
assert "-Int(voice.quality.rawValue)" in manager
setter = manager[manager.index("public func setChosenVoice"):manager.index("public func installedFrenchVoices")]
assert setter.index("guard installedFrenchVoices().contains") < setter.index("UserDefaults.standard.set(identifier")
assert manager.index("agentVoices[agent] = chosen") < manager.index("for agent in orderedAgents where")
assert "preview(voiceIdentifier:" in manager and "utterance.voice = voice" in manager
assert "pitchMultiplier" not in manager and "pitchMultiplier" not in legacy
bridge = (Path(__file__).parent / "restore_website_voice_bridge.py").read_text()
assert "pitchMultiplier" not in bridge, "The website guide repair must preserve native voice pitch"
for src in (manager, bridge):
    guide = src.split("private func websiteGuideUtterance", 1)[1].split("private func speakNextWebsiteGuideItem", 1)[0]
    assert "utterance.voice = getSiriVoice(for: agent)" in guide
assert 'AgentVoicePickerView(agent: .sarah, canadianFrenchOnly: true)' in settings
assert 'AgentVoicePickerView(agent: agent)' in settings  # retain the full picker
assert 'Self.regions.filter { $0.code == "fr-CA" }' in settings
assert "Ton choix reste enregistré" in settings and "Lire et énoncer (ou Contenu énoncé)" in settings
assert "Text(voice.name)" in settings and "AgentVoiceManager.systemVoiceListDidChange" in settings
print("Native French voice selection: source checks passed.")
