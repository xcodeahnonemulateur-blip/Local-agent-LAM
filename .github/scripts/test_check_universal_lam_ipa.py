from hashlib import sha256
from io import BytesIO
import plistlib
import struct
import unittest
from zipfile import ZipFile

from check_universal_lam_ipa import verify, version

MODEL = b"GGUFfixture"


def binary(major=15, minor=5, platform=2, subtype=0):
    return (struct.pack("<8I", 0xFEEDFACF, 0x0100000C, subtype, 2, 1, 24, 0, 0)
            + struct.pack("<6I", 0x32, 24, platform, major << 16 | minor << 8, 27 << 16, 0))


def ipa(minimum="15.5", lib=None, model=True, watch_build="1226", extra=None):
    app = "Payload/SarahIA.app/"
    data = BytesIO()
    with ZipFile(data, "w") as archive:
        archive.writestr(app + "Info.plist", plistlib.dumps({
            "CFBundleIdentifier": "com.localagentllm.apple",
            "CFBundleExecutable": "SarahIA", "MinimumOSVersion": minimum,
            "CFBundleVersion": "1226", "CFBundleShortVersionString": "3.1.2",
        }))
        archive.writestr(app + "SarahIA", binary())
        archive.writestr(app+"Frameworks/llama.framework/Info.plist", plistlib.dumps({"CFBundleExecutable":"llama"}))
        archive.writestr(app+"Frameworks/llama.framework/llama", lib or binary())
        archive.writestr(app+"Watch/SarahiaWatch.app/Info.plist", plistlib.dumps({
            "WKCompanionAppBundleIdentifier": "com.localagentllm.apple",
            "CFBundleVersion": watch_build, "CFBundleShortVersionString": "3.1.2",
        }))
        if extra:
            archive.writestr(app + extra, b"fixture")
        if model:
            archive.writestr(app+"LAMModels/lite.gguf", MODEL)
    return ZipFile(data)


class ReleaseGateTests(unittest.TestCase):
    def check(self, **kw):
        with ipa(**kw) as archive:
            return verify(archive, oldest=version("15.8.8"), model="LAMModels/lite.gguf",
                          digest=sha256(MODEL).hexdigest())

    def test_compatible_ipa(self):
        self.assertEqual(self.check(), ("1226", 2))

    def test_current_app_deployment_pin(self):
        with self.assertRaisesRegex(ValueError, "advertises"):
            self.check(minimum="16.2")

    def test_current_llama_deployment_pin_despite_host_compatibility(self):
        with self.assertRaisesRegex(ValueError, r"llama.*16\.4"):
            self.check(lib=binary(16, 4))

    def test_arm64e_only_not_accepted(self):
        with self.assertRaisesRegex(ValueError, "ARM64e-only"):
            self.check(lib=binary(subtype=2))

    def test_simulator_binary_not_accepted(self):
        with self.assertRaisesRegex(ValueError, "iOS device build"):
            self.check(lib=binary(platform=7))

    def test_missing_bundled_model_is_blocking(self):
        with self.assertRaisesRegex(ValueError, "not embedded"):
            self.check(model=False)

    def test_pack_only(self):
        with ipa(model=False, extra="WhisperModels/whisper.cpp-MIT.txt") as archive:
            self.assertEqual(verify(archive, oldest=version("15.8.8")), ("1226", 2))

    def test_pack_only_blocks_weights(self):
        for file in ("LegacyModels/qwen.gguf", "model.SAFETENSORS", "WhisperModels/ggml-base.bin",
                     "WhisperModels/speech.bin", "Watch/SarahiaWatch.app/ggml-turbo.bin"):
            with self.subTest(file=file), ipa(model=False, extra=file) as archive:
                with self.assertRaisesRegex(ValueError, "Unexpected embedded weights"):
                    verify(archive, oldest=version("15.8.8"))

    def test_watch_build_must_match(self):
        with self.assertRaisesRegex(ValueError, "companion is not paired"):
            self.check(watch_build="1225")


if __name__ == "__main__":
    unittest.main()
