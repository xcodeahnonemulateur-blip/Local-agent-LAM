#!/usr/bin/env python3
"""The camera must fail safely on unsupported or restricted devices."""
from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA/Views"
chat = (root / "ChatScreenView.swift").read_text()
voice = (root / "VoiceOrbModalView.swift").read_text()

class CameraContract(unittest.TestCase):
    def test_both_entry_points_check_camera_and_explain_failure(self):
        for screen in (chat, voice):
            self.assertIn("if let notice = LAMCameraAvailability.problem()", screen)
            self.assertIn('.alert("Caméra indisponible"', screen)
            self.assertIn("LAMCameraPicker { image in", screen)

    def test_shared_picker_guarded_no_photo_library_fallback(self):
        helper = chat.split("enum LAMCameraAvailability {", 1)[1]
        picker = helper.split("struct LAMCameraPicker:", 1)[1].split("// MARK:", 1)[0]
        self.assertIn("UIImagePickerController.isSourceTypeAvailable(.camera)", helper)
        self.assertIn("AVCaptureDevice.authorizationStatus(for: .video)", helper)
        self.assertIn("case .denied:", helper)
        self.assertLess(picker.index("LAMCameraAvailability.problem()"), picker.index("picker.sourceType = .camera"))
        self.assertNotIn(".photoLibrary", picker)
        self.assertNotIn("picker.sourceType = .camera", voice)

if __name__ == "__main__":
    unittest.main()
