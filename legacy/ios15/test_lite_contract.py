#!/usr/bin/env python3
from pathlib import Path
import re
import unittest

root = Path(__file__).resolve().parent
repo = root.parents[1]
app = (root / "Sources/LAMLiteApp.swift").read_text()
chat = (root / "Sources/LiteChatView.swift").read_text()
bridge = (root / "Sources/LAMLiteBridge.c").read_text()
project = (root / "project.yml").read_text()
builder = (root / "build-engine.sh").read_text()
workflow = (repo / ".github/workflows/lam-lite-ios15.yml").read_text()

class LiteContracts(unittest.TestCase):
    def test_isolated_iphone15_target(self):
        for setting in ('deploymentTarget: "15.0"', 'com.localagentllm.apple.lite', 'TARGETED_DEVICE_FAMILY: "1"'):
            self.assertIn(setting, project)
        self.assertIn("CODE_SIGNING_ALLOWED=NO", workflow)
        self.assertIn("branches: [ci/lam-lite-ios15]", workflow)
        self.assertNotRegex(workflow, r'altool|appstoreconnect|watchos')

    def test_native_limited_studio(self):
        self.assertIn("import SceneKit", app)
        self.assertIn("LiteChatView()", app)
        self.assertIn("preferredFramesPerSecond = 24", app)
        self.assertNotIn("import RealityKit", app)
        self.assertNotIn("import WebKit", app)

    def test_explicit_and_verified_local_download(self):
        self.assertEqual(chat.count("URLSession"), 1)
        self.assertIn("URLSession.shared.download(from: source)", chat)
        self.assertIn('Button("Installer le modèle local · 415 Mo", action: install)', chat)
        self.assertRegex(chat, r'static let digest = "[a-f0-9]{64}"')
        self.assertLess(chat.index("guard checksum == digest"), chat.index("moveItem(at: temporary, to: target)"))
        self.assertIn("try LitePack.answer(clean, model: model)", chat)

    def test_cpu_engine_budgets_for_older_phone(self):
        for setting in ("CMAKE_OSX_ARCHITECTURES=arm64", "CMAKE_OSX_DEPLOYMENT_TARGET=15.0",
                        "GGML_CPU_ARM_ARCH=armv8-a", "GGML_METAL=OFF"):
            self.assertIn(setting, builder)
        for setting in ("params.n_ctx = 256", "params.n_threads = 2", "i < 48",
                        "model_params.use_mmap = true", "llama_model_free(model)"):
            self.assertIn(setting, bridge)

if __name__ == "__main__":
    unittest.main()
