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
        self.assertIn("Self.translateStudioLine(witness)", analysis)
        self.assertIn("Self.translateStudioLine(cue.hebrew)", analysis)
        self.assertIn("TranslationEngine.shared.translateStudioHebrew(text)", analysis)
        engine = (APP / "Services/TranslationEngine.swift").read_text()
        studio_engine = engine.split("func translateStudioHebrew", 1)[1].split("static let offlinePairFinished", 1)[0]
        self.assertIn('from: "he", to: "fr", allowModelDownload: false', studio_engine)
        self.assertIn('translateOnDevice(clean, from: "he", to: "fr")', studio_engine)
        self.assertNotIn("prepareOfflinePacks", studio_engine)
        self.assertNotIn("engine: .none", studio_engine)
        self.assertIn("!MotionDubAnalysis.hasHebrew(result.text)", analysis)
        self.assertNotIn("prepareOfflinePacks", analysis)
        for marker in ('supportedRecognitionLanguages()', 'language: nil', 'isPredominantlyHebrew(text)', 'private static let pcmRate = 16_000',
                       'AVAssetReaderAudioMixOutput', 'spec.mSampleRate == Double(pcmRate)'):
            self.assertIn(marker, STUDIO)

    def test_export_uses_timed_mix_and_never_clips_words_to_fit(self):
        export = STUDIO.split("static func renderDub", 1)[1].split("private static func synthesize", 1)[0]
        for marker in ("narration.insertTimeRange(segment", "nextStart", "natural <= room * 1.22",
                       "toEndVolume: original", "toEndVolume: 1", "session.audioMix = mix",
                       "preferredTransform", "originalControls", "session.cancelExport()"):
            self.assertIn(marker, export)

    def test_long_dub_uses_a_bounded_stream_and_preserves_a_french_intro(self):
        for scope in ("static func read(", "static func renderDub("):
            scoped = STUDIO.split(scope, 1)[1].split("static func ", 1)[0]
            self.assertNotIn("<= 180", scoped)
        self.assertIn("let windowSize = pcmRate * 10", STUDIO)
        self.assertIn("let count = min(windowSize - pcm.count", STUDIO)
        self.assertIn("pcm.removeFirst(end)", STUDIO)
        self.assertIn("coverage.gaps(from: offset, to: windowEnd)", STUDIO)
        self.assertIn("timelineOffset: start", STUDIO)
        self.assertIn("frenchSRT ? text : ", STUDIO)

    @unittest.skipUnless(shutil.which("swift"), "Swift Foundation toolchain not available")
    def test_real_srt_parser(self):
        model = STUDIO.split("private struct MotionDubCue", 1)[1].split("private enum MotionDubError", 1)[0]
        hebrew = STUDIO.split("    static func hasHebrew", 1)[1].split("    static func read", 1)[0]
        parser = STUDIO.split("    static func parseSRT", 1)[1].split("    private static func recognizeCaptions", 1)[0]
        start = STUDIO.split("    static func startOffset", 1)[1].split("    static func parseSRT", 1)[0]
        coverage = STUDIO.split("private struct MotionDubCueCoverage", 1)[1].split("private enum MotionDubAnalysis", 1)[0]
        fixture = r'''
let sample = "\u{feff}2\r\n00:00:02,000 --> 00:00:04,000\r\n<i>אני הולך ברגל</i>\r\n \r\n1\r\n00:00:00,800 --> 00:00:01,600\r\nלא במכונית\r\n\r\n3\r\n00:00:01,600 --> 00:00:01,900\r\nFrench only\r\n\r\n4\r\n00:00:90,000 --> 00:01:35,000\r\nשגיאה"
let parsed = MotionDubAnalysis.parseSRT(sample, duration: 3)
precondition(parsed.map(\.hebrew) == ["לא במכונית", "אני הולך ברגל"])
precondition(parsed.map(\.start) == [0.8, 2.0])
precondition(parsed.map(\.end) == [1.6, 3.0])
precondition(parsed.allSatisfy { $0.french.isEmpty })
let full = "1\n00:00:02,000 --> 00:00:04,000\nBonjour\n\n2\n00:32:15,000 --> 00:32:18,000\nMerci"
let late = MotionDubAnalysis.parseSRT(full, duration: 1939, start: 5, frenchSRT: true)
precondition(late.count == 1 && late[0].start == 1935 && late[0].end == 1938 && late[0].french == "Merci")
precondition(MotionDubAnalysis.startOffset("32:19") == 1939)
precondition(MotionDubAnalysis.startOffset("12:72") == nil)
var mask = MotionDubCueCoverage(parsed)
let gaps = mask.gaps(from: 0, to: 5)
precondition(gaps.count == 3 && gaps[0].0 == 0 && gaps[0].1 == 0.8 && gaps[1].0 == 1.6 && gaps[1].1 == 2 && gaps[2].0 == 3 && gaps[2].1 == 5)
let tail = mask.gaps(from: 1936, to: 1939)
precondition(tail.count == 1 && tail[0].0 == 1936 && tail[0].1 == 1939)
'''
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "main.swift"
            file.write_text("import Foundation\nstruct MotionDubCue" + model
                            + "struct MotionDubCueCoverage" + coverage
                            + "enum MotionDubAnalysis {\nstatic func hasHebrew" + hebrew
                            + "static func startOffset" + start + "static func parseSRT" + parser + "\n}\n" + fixture)
            subprocess.run(["swift", str(file)], check=True)


if __name__ == "__main__":
    unittest.main()
