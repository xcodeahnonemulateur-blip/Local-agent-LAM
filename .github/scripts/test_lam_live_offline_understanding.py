#!/usr/bin/env python3
"""Source regression guards plus a native Swift fixture on hosts with Swift."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
SERVICES = ROOT / "Services"
LIVE = (SERVICES / "LiveSpeechTranslationPipeline.swift").read_text()
ENGINE = (SERVICES / "TranslationEngine.swift").read_text()
VIEW = (ROOT / "Views/LiveTranslationView.swift").read_text()
LEGACY = (ROOT / "Views/LAMLegacyHomeView.swift").read_text()


class OfflineLiveRegression(unittest.TestCase):
    def test_partial_never_spoken_if_final_transcription_failed(self):
        final = LIVE.split("private func finalizeWhisperSegment", 1)[1].split("// MARK:", 1)[0]
        self.assertNotIn("finalText ?? partialText", final)
        self.assertIn('translated: "Traduction indisponible · phrase mal entendue.', final)
        self.assertLess(final.index("guard let text = finalText?"), final.index("translateAndSpeak(text: text"))

    def test_stream_finalizes_after_audio_silence_not_delivery_silence(self):
        audio = LIVE.split("private func appendToWhisper", 1)[1].split("private func convertTo16kMono", 1)[0]
        final = LIVE.split("private func finalizeWhisperSegment", 1)[1].split("// MARK:", 1)[0]
        self.assertNotIn("CACurrentMediaTime", audio)
        self.assertIn("_whisperSamples.count - _whisperLastVoiceFrame", audio)
        self.assertIn("_whisperVoicedFrames < whisperMinimumVoicedFrames", audio)
        self.assertIn("quietFrames >= whisperEndSilenceFrames", audio)
        self.assertIn("streamToFinalize = _whisperStreamID", audio)
        self.assertIn("_whisperStreamID == streamID, _whisperFinalizeRequested", final)

    def test_apple_recognition_cannot_upload_live_audio(self):
        apple = LIVE.split("private func startAppleSession", 1)[1].split("private func handleAppleRecognition", 1)[0]
        self.assertIn("recognizer.supportsOnDeviceRecognition", apple)
        self.assertLess(apple.index("request.requiresOnDeviceRecognition = true"), apple.index("recognizer.recognitionTask"))

    def test_in_app_offline_status_and_download_on_both_device_paths(self):
        self.assertIn("OfflineLiveLanguageRow(source: pair.sourceLanguage, target: pair.targetLanguage)", VIEW)
        self.assertIn("OfflineLiveLanguageRow(source: pair.sourceLanguage, target: pair.targetLanguage)", LEGACY)
        self.assertIn("engine.livePackState(from: source, to: target)", VIEW)
        self.assertIn("engine.prepareOfflinePacks(for: [source, target])", VIEW)
        self.assertIn('Label("Langues installées sur l’iPhone"', VIEW)

    def test_exact_transport_glossary_does_not_replace_tokens(self):
        expected = {"he|fr|ברגל": "À pied", "he|fr|במכונית": "En voiture",
                    "he|fr|לא, ברגל": "Non, à pied", "he|fr|לא ברגל": "Pas à pied",
                    "fr|he|à pied": "ברגל", "fr|he|en voiture": "במכונית"}
        dictionary = ENGINE.split("private let offlineTransportDict", 1)[1].split("private let fastLocalDict", 1)[0]
        for key, value in expected.items():
            with self.subTest(key=key):
                self.assertIn(f'"{key}": "{value}"', dictionary)
        self.assertIn("offlineTransportDict[normalizedKey]", ENGINE)

    @unittest.skipUnless(shutil.which("swiftc"), "requires a Swift toolchain")
    def test_native_swift_exact_phrases_work_without_language_models(self):
        fixture = r'''
import Foundation
@main struct TestOfflineTranslation {
    static func main() async {
        let cases: [(String, String, TranslationEngine.TargetLanguage, String)] = [
            ("בְּרֶגֶל!", "he", .french, "À pied"),
            ("\u{200F} בַּמְּכוֹנִית. ", "he", .french, "En voiture"),
            ("לֹא, בְּרֶגֶל.", "he", .french, "Non, à pied"),
            ("לא   ברגל", "he", .french, "Pas à pied"),
            (" EN VOITURE! ", "fr", .hebrew, "במכונית"),
            ("Je suis à pied.", "fr", .hebrew, "אני ברגל")
        ]
        for (input, source, target, expected) in cases {
            let result = await TranslationEngine.shared.translateDetailed(
                text: input, sourceLang: source, targetLang: target, quality: .best, allowModelDownload: false)
            precondition(result?.text == expected && result?.engine == .dictionary, input)
        }
        let missing = await TranslationEngine.shared.translateDetailed(
            text: "ברגל אנחנו נגיע כל הדרך עד התחנה", sourceLang: "he", targetLang: .french,
            quality: .best, allowModelDownload: false)
        // No Apple/ML Kit in the standalone binary: an unknown full sentence is not an alias.
        precondition(missing == nil)
    }
}
'''
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            main = path / "Fixture.swift"
            main.write_text(fixture)
            binary = path / "translation-test"
            subprocess.run(["swiftc", "-swift-version", "5", str(main),
                            str(SERVICES / "TranslationEngine.swift"),
                            str(SERVICES / "OfflineTranslationAssetLoader.swift"),
                            "-o", str(binary)], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    unittest.main()
