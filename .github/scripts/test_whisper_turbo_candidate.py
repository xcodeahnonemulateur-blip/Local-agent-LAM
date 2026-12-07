"""Static checks. Does not benchmark the models or execute Swift."""
from pathlib import Path
import re
import unittest

root = Path(__file__).resolve().parents[2]
src = (root / "SarahIA/SarahIA/Services/LiveSpeechTranslationPipeline.swift").read_text()
package = (root / ".github/workflows/lam-testflight-1226.yml").read_text()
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

    def test_three_pinned_models_are_packaged(self):
        download = (root / ".github/scripts/stage_whisper_variants.sh").read_text()
        self.assertIn("394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", download)
        self.assertIn("ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb", download)
        self.assertLess(download.index("shasum"), download.index("mv -f"))
        build = re.search(r"(?m)^\s+LAM_BUILD_NUMBER: '(\d+)'$", package)
        self.assertIsNotNone(build)
        self.assertIn(f"branches: [ci/lam-native-testflight-{build.group(1)}]", package)
        for model in (turbo, small, "ggml-base"):
            self.assertIn(f"WhisperModels/{model}.bin", package)
        self.assertLess(package.index("stage_whisper_variants.sh"), package.index("ipa-entries.txt"))


if __name__ == "__main__":
    unittest.main()
