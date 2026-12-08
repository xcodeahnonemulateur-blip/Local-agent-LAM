#!/usr/bin/env python3
"""Source contract only: no Swift build, simulator, network, or audio required.

Paired-device acceptance (run separately when authorized): in both HE→FR and
FR→HE, speak a short fragment followed by a longer sentence. A delayed partial
must never be paired with the newer original or spoken as its final translation.
Feed the same source twice to confirm that an exact-match partial is reusable.
"""
from pathlib import Path
import sys
import unittest

PIPELINE = (
    Path(__file__).resolve().parents[2]
    / "SarahIA/SarahIA/Services/LiveSpeechTranslationPipeline.swift"
)
if len(sys.argv) > 1:
    PIPELINE = Path(sys.argv.pop(1))


class PartialTranslationContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = PIPELINE.read_text(encoding="utf-8")

    def section(self, start, end):
        first = self.source.index(start)
        return self.source[first:self.source.index(end, first + len(start))]

    def test_partial_records_the_exact_recognized_source(self):
        sample = self.section("private struct PartialTranslation", "private var currentPartialTranslation")
        self.assertIn("let sourceText: String", sample)
        self.assertEqual(sample.count(".trimmingCharacters(in: .whitespacesAndNewlines)"), 2)
        visible = self.section("private func showPartial", "private func schedulePartialTranslation")
        self.assertIn("$0.matches(text) ? $0 : nil", visible)

    def test_late_partial_requires_matching_pipeline_segment_and_text(self):
        pending = self.section("private func schedulePartialTranslation", "private func translateAndSpeak")
        self.assertEqual(pending.count("self.pipelineEpoch == epoch"), 2)
        self.assertIn("segmentId == self.currentSegmentId", pending)
        self.assertIn("PartialTranslation(sourceText: text", pending)
        self.assertLess(pending.index("if partial.matches(self.currentOriginalText)"), pending.index("self.publishLocalItem"))

    def test_final_visual_and_spoken_fallback_use_only_exact_matching_partial(self):
        final = self.section("private func translateAndSpeak", "private func speak")
        self.assertIn("let matchingPartial = partial.flatMap { $0.matches(text) ? $0 : nil }", final)
        self.assertIn('translated: matchingPartial?.translatedText ?? "…"', final)
        self.assertIn("matchingPartial: matchingPartial, willSpeak: willSpeak", final)
        self.assertIn("guard let translated = actual?.text ?? matchingPartial?.translatedText else", final)
        self.assertIn("self.finishWithoutTranslation(phrase)", final)
        self.assertIn("if willSpeak { self.speak(translated", final)
        self.assertIn("epoch == self.pipelineEpoch", final)

    def test_both_recognition_engines_share_the_final_gate(self):
        apple = self.section("private func finalizeAppleSegment", "private func startWhisperSession")
        whisper = self.section("private func finalizeWhisperSegment", "private func showPartial")
        for engine in (apple, whisper):
            self.assertIn("translateAndSpeak(text: text", engine)
            self.assertIn("partial: partial", engine)


if __name__ == "__main__":
    unittest.main()
