"""Offline video entry point, guardrails, and an executable SRT fixture on Swift hosts."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

APP = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
STUDIO = (APP / "Views/MotionDesignStudioView.swift").read_text()


class VideoDubTests(unittest.TestCase):
    def test_from_chat_and_skills_to_review_export(self):
        chat = (APP / "ViewModels/ChatViewModel.swift").read_text()
        settings = (APP / "Views/SettingsView.swift").read_text()
        for value in ('"ouvre le studio video"', '"doublage video"'):
            self.assertIn(value, chat)
        self.assertIn('title: "Studio vidéo"', settings)
        self.assertIn('Button("Importer un fichier .srt")', STUDIO)
        self.assertIn("ForEach($cues)", STUDIO)
        self.assertIn('Button("Exporter la vidéo doublée")', STUDIO)
        self.assertIn("preview = AVPlayer(url: result)", STUDIO)

    def test_transcription_and_translation_do_not_download(self):
        analysis = STUDIO.split("private func analyzeDub", 1)[1].split("private func exportDub", 1)[0]
        self.assertIn('sourceLang: "he", targetLang: .french', analysis)
        self.assertIn("allowModelDownload: false", analysis)
        self.assertIn("result.engine != .none", analysis)
        self.assertIn("!MotionDubAnalysis.hasHebrew(result.text)", analysis)
        self.assertNotIn("prepareOfflinePacks", analysis)
        for marker in ('supportedRecognitionLanguages()', 'language: "he"', 'private static let pcmRate = 16_000',
                       'AVAssetReaderAudioMixOutput', 'spec.mSampleRate == Double(pcmRate)'):
            self.assertIn(marker, STUDIO)

    def test_export_uses_timed_mix_and_never_clips_words_to_fit(self):
        export = STUDIO.split("static func renderDub", 1)[1].split("private static func synthesize", 1)[0]
        for marker in ("narration.insertTimeRange(segment", "nextStart", "natural <= room * 1.22",
                       "toEndVolume: original", "toEndVolume: 1", "session.audioMix = mix",
                       "preferredTransform", "originalControls", "session.cancelExport()"):
            self.assertIn(marker, export)

    @unittest.skipUnless(shutil.which("swift"), "Swift Foundation toolchain not available")
    def test_real_srt_parser(self):
        model = STUDIO.split("private struct MotionDubCue", 1)[1].split("private enum MotionDubError", 1)[0]
        hebrew = STUDIO.split("    static func hasHebrew", 1)[1].split("    static func read", 1)[0]
        parser = STUDIO.split("    static func parseSRT", 1)[1].split("    private static func recognizeCaptions", 1)[0]
        fixture = r'''
let sample = "\u{feff}2\r\n00:00:02,000 --> 00:00:04,000\r\n<i>אני הולך ברגל</i>\r\n \r\n1\r\n00:00:00,800 --> 00:00:01,600\r\nלא במכונית\r\n\r\n3\r\n00:00:01,600 --> 00:00:01,900\r\nFrench only\r\n\r\n4\r\n00:00:90,000 --> 00:01:35,000\r\nשגיאה"
let parsed = MotionDubAnalysis.parseSRT(sample, duration: 3)
precondition(parsed.map(\.hebrew) == ["לא במכונית", "אני הולך ברגל"])
precondition(parsed.map(\.start) == [0.8, 2.0])
precondition(parsed.map(\.end) == [1.6, 3.0])
precondition(parsed.allSatisfy { $0.french.isEmpty })
'''
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "main.swift"
            file.write_text("import Foundation\nstruct MotionDubCue" + model
                            + "enum MotionDubAnalysis {\nstatic func hasHebrew" + hebrew
                            + "static func parseSRT" + parser + "\n}\n" + fixture)
            subprocess.run(["swift", str(file)], check=True)


if __name__ == "__main__":
    unittest.main()
