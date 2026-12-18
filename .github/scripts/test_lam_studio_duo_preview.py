"""Studio Duo UI source contracts and numerical aspect-fit fixtures (not simulator tests)."""
from pathlib import Path
import math
import unittest

SOURCE = (Path(__file__).resolve().parents[2] /
          "SarahIA/SarahIA/Views/LAMAppStudioView.swift").read_text()


def section(first, last):
    return SOURCE.split(first, 1)[1].split(last, 1)[0]


class StudioDuoContracts(unittest.TestCase):
    def test_device_presets_use_hardware_display_ratios_not_asc_assets(self):
        pose = section("private enum StudioDuoPose", "private struct StudioNativeEditor")
        self.assertIn("CGSize(width: 1398, height: 2034)", pose)
        self.assertIn("CGSize(width: 2670, height: 1878)", pose)
        self.assertIn("displayPixels.width / 3", pose)
        self.assertEqual([(w // 3, h // 3) for w, h in ((1398, 2034), (2670, 1878))],
                         [(466, 678), (890, 626)])

    def test_duo_is_same_real_editor_board_and_can_follow_prototype_links(self):
        workspace = section("private var phoneWorkspace", "private func handlePhoneEvent")
        duo = section("private struct StudioDuoPreview", "private struct StudioSimulatorProjectPreview")
        self.assertIn("board: phoneScreen, screenID: $previewScreenID", workspace)
        self.assertIn("standardPhoneWorkspace", workspace)
        self.assertIn('Picker("Position de l’iPhone Duo", selection: $pose)', duo)
        self.assertIn("StudioCanvas(board: board", duo)
        for token in ("onSelect: editing ? onSelect", "onDrag: editing ? onDrag",
                      "onLink: editing ? nil : openLinkedScreen", "screenID = destination"):
            self.assertIn(token, duo)
        self.assertNotIn("resize(", duo)
        self.assertNotIn("project.screens[", duo)

    def test_editor_resize_is_explicit_and_saved_board_labels_feed_existing_agent(self):
        self.assertIn('Button("iPhone Duo plié · 466 × 678") { resizeForDuo(.folded) }', SOURCE)
        self.assertIn('Button("iPhone Duo déplié · 890 × 626") { resizeForDuo(.unfolded) }', SOURCE)
        self.assertIn("StudioDuoPose.agentHint(for: board)", SOURCE)
        hint = section("static func agentHint(for board:", "static func aspectFit")
        self.assertIn("Double($0.boardSize.width) == board.w", hint)
        self.assertIn("Double($0.boardSize.height) == board.h", hint)
        self.assertIn("Garde ce format sauf demande explicite", hint)

    def test_proportional_containment_small_portrait_and_wide_workspace(self):
        self.assertIn("let scale = min(bounds.width / content.width, bounds.height / content.height)", SOURCE)
        duo = section("private struct StudioDuoPreview", "private struct StudioSimulatorProjectPreview")
        self.assertEqual(duo.count("StudioDuoPose.aspectFit"), 2)
        for width, height in ((1398, 2034), (2670, 1878), (390, 844)):
            for bound_w, bound_h in ((304, 90), (359, 203), (270, 450), (724, 134)):
                k = min(bound_w / width, bound_h / height)
                fitted_w, fitted_h = width * k, height * k
                self.assertLessEqual(fitted_w, bound_w + 1e-8)
                self.assertLessEqual(fitted_h, bound_h + 1e-8)
                self.assertTrue(math.isclose(fitted_w / fitted_h, width / height))


if __name__ == "__main__":
    unittest.main()
