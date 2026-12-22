"""Static checks. Does not benchmark the models or execute Swift."""
from pathlib import Path
import re
import unittest

root = Path(__file__).resolve().parents[2]
src = (root / "SarahIA/SarahIA/Services/LiveSpeechTranslationPipeline.swift").read_text()
package = (root / ".github/workflows/lam-testflight-1254.yml").read_text()
turbo = "ggml-large-v3-turbo-q5_0"
small = "ggml-small-q5_1"


class WhisperFamiliesTests(unittest.TestCase):
    def test_device_policy_has_distinct_iphone_x_and_15_families(self):
        mapping = src.split("private static func deviceTier", 1)[1].split("private static var eligibleEnhancedTiers", 1)[0]
        self.assertIn('identifier == "iPhone10,3" || identifier == "iPhone10,6" { return .small }', mapping)
        self.assertIn("case 11...15: return .small", mapping)
        self.assertIn("case 16: return (variant == 1 || variant == 2) ? .turbo : .small", mapping)
        self.assertIn("case 17...19: return .turbo", mapping)
        self.assertIn("default: return .base", mapping)

    def test_enhanced_profiles_are_only_attempted_with_headroom(self):
        eligibility = src.split("private static var eligibleEnhancedTiers", 1)[1].split("static var hasEligibleEnhancedModel", 1)[0]
        for prerequisite in ("#available(iOS 16.2, *)", "!targetEnvironment(simulator)",
                             "!isAppInBackground", "os_proc_available_memory()", "isLowPowerModeEnabled"):
            self.assertIn(prerequisite, eligibility)
        self.assertIn("if memory >= 1_800_000_000 { return [.turbo, .small] }", eligibility)
        self.assertIn("case .small: return memory >= 850_000_000 ? [.small] : []", eligibility)

    def test_enhanced_variants_are_gpu_only_with_bounded_downgrade(self):
        load = src.split("for tier in Self.eligibleEnhancedTiers", 1)[1].split("contextTier = .base", 1)[0]
        self.assertIn("useGPU: true", load)
        self.assertNotIn("useGPU: false", load)
        self.assertIn("failedEnhancedTiers.insert(contextTier)", src)
        self.assertIn("where !failedEnhancedTiers.contains(tier)", src)
        self.assertIn("return runInference(audio, language: language)", src)
        self.assertIn("params.translate = false", src)

    def test_models_are_delivered_after_install(self):
        installer = (root / "SarahIA/SarahIA/ContentView.swift").read_text()
        for name in (turbo, small, "ggml-base-q5_1"):
            self.assertIn(name + ".bin", installer)
        self.assertIn("digest == asset.sha", installer)
        self.assertIn("394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", installer)
        self.assertIn("ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb", installer)
        for workflow in (package, (root / "codemagic.yaml").read_text()):
            self.assertNotIn("stage_whisper_variants.sh", workflow)
            self.assertNotIn("LAM_LEGACY_MODEL", workflow)
            self.assertNotIn("WhisperModels/ggml-", workflow)
            self.assertIn("--pack-only", workflow)
            self.assertIn("WhisperModels/OpenAI-Whisper-MIT.txt", workflow)


if __name__ == "__main__":
    unittest.main()
