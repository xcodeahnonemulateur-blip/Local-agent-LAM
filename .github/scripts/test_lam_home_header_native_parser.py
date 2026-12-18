#!/usr/bin/env python3
"""Synthetic parser cases; do not call these simulator results."""
import unittest
from lam_home_header_native import verify


def fixture(vision=" [0,0][0,0]", chat="[187,60][261,104]", menu="[12,60][56,104]"):
    return {"attributes": {}, "children": [
        {"attributes": {"resource-id": "sarah.menu.button", "bounds": menu}},
        {"attributes": {"resource-id": "sarah.mode.vision", "bounds": vision}},
        {"attributes": {"resource-id": "sarah.mode.chat", "bounds": chat}},
    ]}


class HierarchyParser(unittest.TestCase):
    def test_centered_real_coordinate_form(self):
        tree = fixture(vision="[114,60][179,104]")
        self.assertEqual(verify(tree, "sarah", 375)["center_error_points"], 0)

    def test_off_center_controls_fail(self):
        tree = fixture(vision="[84,60][149,104]", chat="[157,60][231,104]")
        with self.assertRaisesRegex(AssertionError, "not centered"):
            verify(tree, "sarah", 375)

    def test_overlapping_modes_fail(self):
        tree = fixture(vision="[114,60][191,104]")
        with self.assertRaisesRegex(AssertionError, "overlap"):
            verify(tree, "sarah", 375)

    def test_missing_frame_does_not_pass(self):
        tree = fixture()
        with self.assertRaises(ValueError):
            verify(tree, "sarah", 375)

    def test_undersized_target_does_not_pass(self):
        tree = fixture(vision="[114,60][179,96]")
        with self.assertRaisesRegex(AssertionError, "hit area"):
            verify(tree, "sarah", 375)


if __name__ == "__main__":
    unittest.main()
