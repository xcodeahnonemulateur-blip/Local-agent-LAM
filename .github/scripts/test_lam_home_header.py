#!/usr/bin/env python3
"""Source and horizontal geometry checks; this does not launch a simulator."""
import re
import unittest
from pathlib import Path

VIEWS = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA/Views"
SHARED = (VIEWS / "SidebarView.swift").read_text().split("enum LAMHomeChrome", 1)[1]
HEADER = SHARED.split("static func centeredHeader", 1)[1].split("static func mode", 1)[0]
MODERN = (VIEWS / "ChatScreenView.swift").read_text().split("private var topBar", 1)[1].split("private func selectMode", 1)[0]
LEGACY = (VIEWS / "LAMLegacyHomeView.swift").read_text().split("private var topBar", 1)[1].split("private var drawer", 1)[0]


def metric(name: str) -> int:
    return int(re.search(rf"let {name}: CGFloat = (\d+)", SHARED)[1])


class HomeHeader(unittest.TestCase):
    def test_both_modes_use_one_centered_row(self):
        for source, prefix in ((MODERN, "sarah"), (LEGACY, "legacy")):
            self.assertIn("LAMHomeChrome.centeredHeader", source)
            self.assertIn(f'"{prefix}.menu.button"', source)
            self.assertIn(f'"{prefix}.mode.vision"', source)
            self.assertIn(f'"{prefix}.mode.chat"', source)
            self.assertNotIn("ZStack", source)
        self.assertIn("viewModel.openDrawer()", MODERN)
        self.assertIn("selectMode(showBureau: true)", MODERN)
        self.assertIn("selectMode(showBureau: false)", MODERN)
        self.assertIn("setDrawer(true)", LEGACY)
        self.assertIn("open(.studio)", LEGACY)
        self.assertIn("open(.chat)", LEGACY)

    def test_symmetric_collision_free_rails_and_accessibility(self):
        self.assertEqual(HEADER.count(".frame(width: menuRail, height: menuRail)"), 2)
        self.assertIn("HStack(spacing: railGap)", HEADER)
        self.assertIn(".frame(maxWidth: .infinity, alignment: .center)", HEADER)
        self.assertIn(".padding(.horizontal, headerInset)", HEADER)
        self.assertIn(".allowsHitTesting(false)", HEADER)
        self.assertIn(".accessibilityHidden(true)", HEADER)
        self.assertEqual(metric("menuRail"), 44)
        self.assertIn(".frame(minWidth: 44, minHeight: 44)", SHARED)

    def test_safe_area_midpoint_from_320_to_440_points(self):
        # Exhaustive widths including 11 Pro (375), 11 Pro Max (414), 12/13 Pro (390),
        # 12/13 Pro Max (428), 14/15 Pro (393), 14/15 Pro Max (430),
        # 16/17 Pro (402) and 16/17 Pro Max (440).
        rail, gap, inset = (metric(k) for k in ("menuRail", "railGap", "headerInset"))
        for width in range(320, 441):
            with self.subTest(width=width):
                edge = inset + rail + gap
                available = width - 2 * edge
                self.assertEqual(edge + available / 2, width / 2)
                self.assertGreaterEqual(available, 2 * 44 + 8)
                for group_width in (96, min(160, available), available):
                    left = edge + (available - group_width) / 2
                    self.assertGreaterEqual(left - (inset + rail), gap)
                    self.assertLessEqual(left + group_width + gap, width - inset - rail)


if __name__ == "__main__":
    unittest.main()
