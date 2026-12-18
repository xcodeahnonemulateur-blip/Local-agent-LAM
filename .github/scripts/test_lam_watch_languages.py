"""Cross-device source contracts for Watch Translate language selection."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA"
WATCH = (ROOT / "SarahiaWatch/SarahiaWatchApp.swift").read_text()
PHONE = (ROOT / "SarahIA/Services/SarahWatchBridge.swift").read_text()


class LanguageSelectionContracts(unittest.TestCase):
    def test_native_controls_call_real_session_command(self):
        for contract in ('Picker("Parler en"', 'Picker("Traduire en"',
                         '"Inverser les langues"', '"he", "fr", "en"',
                         'link.setTranslationLanguages(source: link.targetLanguage, target: link.sourceLanguage)',
                         '.disabled(!link.canChangeTranslationLanguages'):
            self.assertIn(contract, WATCH)

    def test_watch_never_queues_and_checks_ack_epoch_and_transcript(self):
        handler = WATCH.split("func setTranslationLanguages", 1)[1].split("func togglePhoneVoice", 1)[0]
        for contract in ('WCSession.default.isReachable', 'sendMessage(request',
                         'self.pendingLanguageChange == id', 'self.startEpoch == epoch',
                         'reply["sessionStartedAt"] as? Double == sessionAt',
                         'self.lastTranscriptAt <= changedAt'):
            self.assertIn(contract, handler)
        for forbidden in ('transferUserInfo', 'updateApplicationContext', 'audioEngine', 'stop()'):
            self.assertNotIn(forbidden, handler)
        self.assertIn("updatedAt > max(lastTranscriptAt, languageChangeFloor)", WATCH)

    def test_phone_requires_current_paired_watch_session_and_pair(self):
        handler = PHONE.split("func changeWatchLanguages", 1)[1].split("func handlePianoStop", 1)[0]
        for contract in ('session.isPaired', 'session.isWatchAppInstalled', 'session.isReachable',
                         'live.isActive', 'live.microphoneSource == .watch',
                         'sessionAt == activeWatchRequestAt', 'sessionAt > suppressedLaunchAt',
                         'isFreshRequest(requestedAt)', 'requestedAt > latestLanguageRequestAt',
                         'source != target', 'supported.contains(source)', 'supported.contains(target)',
                         'live.languagePair.sourceLanguage', 'live.languagePair.targetLanguage',
                         'var pair = live.languagePair', 'live.setLanguages(pair)'):
            self.assertIn(contract, handler)
        for forbidden in ('isVoiceEnabled =', 'live.stop', 'startFromWatch', 'toggleVoice'):
            self.assertNotIn(forbidden, handler)

if __name__ == "__main__":
    unittest.main()
