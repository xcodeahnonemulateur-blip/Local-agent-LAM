"""Static regression checks for the native Vision office. Run with Python 3."""
from pathlib import Path
import unittest

VIEWS = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA" / "Views"
OFFICE = (VIEWS / "BureauOvaleView.swift").read_text()
CHAT = (VIEWS / "ChatScreenView.swift").read_text()


def section(source, start, end):
    return source.split(start, 1)[1].split(end, 1)[0]


class VisionOfficeTests(unittest.TestCase):
    def test_sarah_has_one_external_monitor_and_a_laptop(self):
        desk = section(OFFICE, "private func buildSarahDesk()", "private func addKeycaps(")
        self.assertEqual(desk.count("externalMonitor"), 1)
        self.assertEqual(desk.count("let monitor = shape("), 1)
        self.assertIn('laptop.name = "sarah.workstation.macbook"', desk)
        self.assertEqual(desk.count("texturePlate(desktop,"), 2)

    def test_wall_starts_dark_and_only_updates_in_a_visible_meeting(self):
        wall = section(OFFICE, "private func buildScreenWall()", "private func buildWorkstation(")
        update = section(OFFICE, "func update() {", "private func shortText(")
        hidden = section(OFFICE, "func setVisible(", "private func completeWebsiteHandoffSoon(")
        self.assertIn("material.diffuse.contents = boardOff", wall)
        self.assertNotIn("material.emission", wall)
        self.assertIn("if isVisible, let end = currentMeetingEnd {", update)
        self.assertIn("updateMeetingBoard(elapsed: elapsed)", update)
        self.assertIn("updateMeetingBoard(elapsed: nil)", update)
        self.assertIn("updateMeetingBoard(elapsed: nil)", hidden)
        self.assertIn("meetingEnd = nil", hidden)
        self.assertIn("guard isVisible, clock == nil", OFFICE)

    def test_each_agent_has_a_desktop_and_defined_limbs(self):
        self.assertIn("buildWorkstation(for: agent", OFFICE)
        station = section(OFFICE, "private func buildWorkstation(", "private func makeRobot(")
        self.assertIn("texturePlate(makeDesktopScreen(for: agent)", station)
        for start, end in [("private func makeSeatedSarah()", "private func buildScreenWall()"),
                           ("private func makeRobot(", "private func addMitten(")]:
            actor = section(OFFICE, start, end)
            self.assertIn("addMitten(", actor)
            self.assertIn("addShoe(", actor)

    def test_camera_is_user_controlled_without_a_focus_button(self):
        self.assertNotIn("sarah.vision.deskFocus", CHAT)
        self.assertNotIn("setSarahFocus", OFFICE)
        self.assertIn("UIPanGestureRecognizer(", OFFICE)
        self.assertIn("UIPinchGestureRecognizer(", OFFICE)

    def test_switching_back_to_chat_does_not_strand_website_handoff(self):
        hidden = section(OFFICE, "func setVisible(", "private func completeWebsiteHandoffSoon(")
        self.assertIn("stop()", hidden)
        self.assertIn('actor.removeAction(forKey: "visit")', hidden)
        self.assertIn("completeWebsiteHandoffSoon(id)", hidden)


if __name__ == "__main__":
    unittest.main()
