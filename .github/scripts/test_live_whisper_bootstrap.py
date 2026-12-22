"""Static source guard for Translate Live model fallback; no iOS build required."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "SarahIA/SarahIA/Services/LiveSpeechTranslationPipeline.swift").read_text()


class TranslateLiveWhisperBootstrapTests(unittest.TestCase):
    def test_voice_models_come_from_verified_pack(self):
        self.assertNotIn('subdirectory: "WhisperModels"', SOURCE)
        self.assertIn('WeightTier.base.installedURL', SOURCE)
        for name in ("speechURL", "smallSpeechURL", "turboSpeechURL"):
            self.assertIn("SarahEnginePackInstaller." + name, SOURCE)

    def test_next_candidate_when_init_fails(self):
        loader = SOURCE.split("private func loadIfNeeded() -> Bool", 1)[1]
        loader = loader.split("private func runInference", 1)[0]
        self.assertIn("for url in Self.modelCandidates", loader)
        self.assertIn("whisper_init_from_file_with_params(url.path, params)", loader)
        self.assertIn("if let cpu = load(url, useGPU: false", loader)
        self.assertIn("if !background, !gpuUnavailable", loader)


if __name__ == "__main__":
    unittest.main()
