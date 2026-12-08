"""Static regression contracts for Translate Live; does not build the app."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
SESSION = (ROOT / "Services/LiveTranslationSession.swift").read_text()
PIPELINE = (ROOT / "Services/LiveSpeechTranslationPipeline.swift").read_text()
ENGINE = (ROOT / "Services/TranslationEngine.swift").read_text()
LEXICON = (ROOT / "Services/OfflineTranslationAssetLoader.swift").read_text()
MODERN = (ROOT / "Views/LiveTranslationView.swift").read_text()
LEGACY = (ROOT / "Views/LAMLegacyHomeView.swift").read_text()

class RouteTests(unittest.TestCase):
    def test_phone_view_does_not_take_over_watch(self):
        self.assertNotIn("session.start()", MODERN)
        self.assertIn("else { session.startPhone(voiceEnabled: pair.isVoiceEnabled) }", MODERN)
        self.assertIn("if !watch.requestStart()", MODERN)
        watch = SESSION.split("public func startFromWatch()", 1)[1].split("func ingestWatchPCM", 1)[0]
        self.assertNotIn("startAudioEngine", watch)

    def test_ios15_explicit_microphone_and_readback(self):
        self.assertIn("session.startPhone(voiceEnabled: readsTranslation)", LEGACY)
        self.assertIn("session.lastError ?? session.recognitionNotice", LEGACY)
        self.assertIn("session.lastError ?? session.recognitionNotice", MODERN)

    def test_bundled_recognition_starts_before_optional_permission(self):
        start = PIPELINE.split("public func startPipeline", 1)[1].split("public func updateLanguagePair", 1)[0]
        self.assertLess(start.index("self.startRecognitionSession()"), start.index("self.requestSpeechAuthorizationIfNeeded"))
        self.assertIn('currentLanguagePair.sourceLanguage == "he"', PIPELINE)
        self.assertIn("return recognizer.supportsOnDeviceRecognition", PIPELINE)

    def test_no_word_for_word_fallback_for_full_live_phrase(self):
        detailed = ENGINE.split("public func translateDetailed", 1)[1].split("static let offlinePairFinished",1)[0]
        self.assertIn(".exactPhrase(clean, from: source, to: target)", detailed)
        self.assertNotIn(".translateOffline(", detailed)
        exact = LEXICON.split("func exactPhrase(", 1)[1].split("public func translateOffline", 1)[0]
        self.assertIn('case ("he", "fr"): return heToFrDict[cleaned]', exact)
        self.assertIn('case ("fr", "he"): return frToHeDict[cleaned]', exact)
        self.assertNotIn("translateByTokens", exact)

    def test_final_phrase_survives_pack_installation_without_late_audio(self):
        for needle in ("waitingForLanguagePack.append(phrase)", "retryWaitingPhrases(for:",
                       "completePhrase(phrase, willSpeak: false, mayWaitForPack: false)",
                       "waitingForLanguagePack.removeAll()", "epoch == self.pipelineEpoch"):
            self.assertIn(needle, PIPELINE)
        self.assertIn("NotificationCenter.default.post(name: TranslationEngine.offlinePairFinished", ENGINE)

    def test_switching_target_invalidates_previous_recognition(self):
        self.assertIn("|| newPair.targetLanguage != self.currentLanguagePair.targetLanguage", PIPELINE)
        self.assertIn('translated.hasPrefix("Traduction indisponible")', SESSION)

if __name__ == "__main__":
    unittest.main()
