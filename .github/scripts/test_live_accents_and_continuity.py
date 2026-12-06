#!/usr/bin/env python3
"""Source checks plus a Foundation-only Swift exercise of accent normalization."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

root = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
pair = (root / "Models/LiveTranslationModels.swift").read_text()
pipe = (root / "Services/LiveSpeechTranslationPipeline.swift").read_text()
session = (root / "Services/LiveTranslationSession.swift").read_text()
ui = (root / "Views/LiveTranslationView.swift").read_text()

class TranslateLiveContract(unittest.TestCase):
    def test_accent_is_not_a_translation_pack(self):
        self.assertIn('case "en": return LiveEnglishAccent.saved', pipe)
        self.assertIn('language: pair.sourceLanguage', pipe)
        self.assertIn('prepareOfflinePacks(for: [languagePair.sourceLanguage, languagePair.targetLanguage])', pipe)
        self.assertIn('private let languages = ["he", "fr", "en"]', ui)

    def test_restart_on_empty_recognizer_result(self):
        self.assertIn('if currentOriginalText.isEmpty { recoverEmptyAppleSession(generation: generation) }', pipe)
        self.assertIn('appleEmptyTerminations >= 2 && LiveWhisperTranscriber.isAvailable', pipe)
        self.assertIn('self.recognitionGeneration == expectedGeneration', pipe)

    def test_recognition_is_not_paused_while_translating(self):
        apple = pipe.split('private func finalizeAppleSegment', 1)[1].split('// MARK: - Mode Whisper', 1)[0]
        self.assertLess(apple.index('startRecognitionSession()'), apple.index('translateAndSpeak('))
        self.assertNotIn('setMicSuspended(true)', apple)
        whisper = pipe.split('let partialText = currentOriginalText', 1)[1].split('// MARK: - Sous-titres', 1)[0]
        self.assertNotIn('setMicSuspended(true)', whisper)

    def test_watch_readback_does_not_replace_recognition(self):
        self.assertIn('live.microphoneSource == .watch && live.prioritizesContinuousWatchListening', pipe)
        self.assertIn('(!(live.headphonesOnly || continuousWatch) || headphones)', pipe)
        self.assertIn('setMicSuspended(!continuousWatch)', pipe)
        self.assertIn('guard playbackPausedMicrophone else { return }', pipe)
        self.assertIn('Écoute continue sur Apple Watch', ui)
        self.assertIn('var prioritizesContinuousWatchListening', session)

    def test_idle_whisper_requires_all_queued_inferences_to_finish(self):
        worker = pipe.split("func transcribe(_ samples:", 1)[1].split("// MARK: Moteur", 1)[0]
        self.assertIn("if skipIfBusy && pendingInferences > 0", worker)
        self.assertLess(worker.index("pendingInferences += 1"), worker.index("queue.async"))
        self.assertLess(worker.index("runInference"), worker.index("pendingInferences -= 1"))
        self.assertIn("self.lock.lock()\n                    self.pendingInferences -= 1\n                    self.lock.unlock()", worker)

    def test_stale_whisper_partial_cannot_unlock_a_new_request(self):
        end = pipe.split("private func endRecognitionSession()", 1)[1].split("private func showUnavailableNoticeOnce", 1)[0]
        self.assertIn("whisperPartialRequestID = nil", end)
        partial = pipe.split("private func runWhisperPartial()", 1)[1].split("private func finalizeWhisperSegment", 1)[0]
        self.assertIn("whisperPartialRequestID = requestID", partial)
        self.assertLess(partial.index("self.whisperPartialRequestID == requestID"), partial.index("self.whisperPartialRequestID = nil"))

    @unittest.skipUnless(shutil.which("swift"), "Swift not available")
    def test_actual_accent_parser(self):
        code = pair.split('/// Paire de langues', 1)[0]
        code += '''
precondition(LiveEnglishAccent.canonical("en_ca") == "en-CA")
precondition(LiveEnglishAccent.canonical("EN-gb") == "en-GB")
precondition(LiveEnglishAccent.canonical("en-001") == "en-001")
precondition(LiveEnglishAccent.canonical("en-ÀB") == nil)
precondition(LiveEnglishAccent.canonical("fr-CA") == nil)
let choices = LiveEnglishAccent.choices(["en_SG", "en-SG", "he_IL"])
precondition(choices.filter { $0 == "en-SG" }.count == 1)
precondition(choices.contains("en-CA") && choices.contains("en-US"))
'''
        with tempfile.TemporaryDirectory() as work:
            script = Path(work) / "accents.swift"
            script.write_text(code)
            subprocess.run(["swift", str(script)], check=True)

if __name__ == "__main__":
    unittest.main()
