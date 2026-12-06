"""Static checks. Does not benchmark Turbo or run Swift on an iPhone."""
from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[2]
src = (root / "SarahIA/SarahIA/Services/LiveSpeechTranslationPipeline.swift").read_text()
package = (root / ".github/workflows/lam-testflight-1226.yml").read_text()
model = "ggml-large-v3-turbo-q5_0"


class TurboCandidateTests(unittest.TestCase):
    def test_turbo_is_not_loaded_on_ios15_simulator_or_in_background(self):
        eligibility = src.split("static var turboEligible", 1)[1].split("private static var modelCandidates", 1)[0]
        for prerequisite in ("#available(iOS 16.2, *)", "!targetEnvironment(simulator)",
                             "!isAppInBackground", "os_proc_available_memory()", "isLowPowerModeEnabled"):
            self.assertIn(prerequisite, eligibility)

    def test_turbo_is_gpu_only_with_base_retry(self):
        load = src.split("if !gpuUnavailable, !turboUnavailable", 1)[1].split("contextUsesTurbo = false", 1)[0]
        self.assertIn("useGPU: true", load)
        self.assertNotIn("useGPU: false", load)
        self.assertIn("return runInference(audio, language: language, retryWithBase: false)", src)
        self.assertIn("params.translate = false", src)

    def test_pinned_model_is_copied_before_signing(self):
        download = (root / ".github/scripts/stage_whisper_turbo.sh").read_text()
        self.assertIn(model, download)
        self.assertIn("394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2", download)
        self.assertLess(download.index("shasum"), download.index("mv -f"))
        self.assertIn("branches: [ci/lam-native-testflight-1226]", package)
        self.assertIn(f"WhisperModels/{model}.bin", package)
        self.assertIn('WhisperModels/ggml-base.bin', package)
        self.assertLess(package.index("stage_whisper_turbo.sh"), package.index('ipa-entries.txt'))


if __name__ == "__main__":
    unittest.main()
