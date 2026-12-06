"""Source and geometry checks for the native Vision layout; no Xcode needed."""
from itertools import combinations
from math import cos, dist, sin
from pathlib import Path
import re
import unittest

OFFICE = (Path(__file__).resolve().parents[2] /
          "SarahIA/SarahIA/Views/BureauOvaleView.swift").read_text()


def section(start, end):
    return OFFICE.split("private func " + start, 1)[1].split("private func " + end, 1)[0]


class RoundTableTests(unittest.TestCase):
    def test_exact_five_seats_and_no_glass_enclosure(self):
        roster = re.search(r"officeAgents: \[AgentType\] = \[(.+)\]", OFFICE)[1]
        self.assertEqual(roster.split(", "), [".nathan", ".ethel", ".yohan", ".esther"])
        self.assertIn('zip(officeAgents, guestAngles)', section("buildGuestSeats", "addOfficeChair"))
        self.assertEqual(OFFICE.count('named: "meeting.chair.Sarah"'), 1)
        self.assertIn("SCNCylinder(radius: tableRadius", section("buildSarahDesk", "addKeycaps"))
        self.assertNotIn("buildBubble", OFFICE)
        self.assertEqual(OFFICE.count("pane.materials = [glazing]"), 1)

    def test_guest_and_sarah_positions_clear_table_and_each_other(self):
        radius = float(re.search(r"tableRadius: CGFloat = ([\d.]+)", OFFICE)[1])
        table_z = float(re.search(r"tableCenter = SCNVector3\(0, 0, ([-\d.]+)\)", OFFICE)[1])
        sarah_z = float(re.search(r"sarahHome = SCNVector3\(0, 0, ([-\d.]+)\)", OFFICE)[1])
        angles = [float(x) for x in re.search(r"guestAngles: \[Float\] = \[(.+)\]", OFFICE)[1].split(", ")]
        guest_distance = float(re.search(r"sin\(angle\) \* ([\d.]+)", section("buildGuestSeats", "addOfficeChair"))[1])
        self.assertEqual(len(set(angles)), 4)
        seats = [(0, sarah_z)] + [(guest_distance * sin(a), table_z + guest_distance * cos(a)) for a in angles]
        for seat in seats:
            self.assertGreater(dist(seat, (0, table_z)), radius + 0.41)
        for a, b in combinations(seats, 2):
            self.assertGreater(dist(a, b), 1.15)

    def test_agents_sit_both_at_their_post_and_when_meeting(self):
        setup = section("buildContent", "buildLights")
        self.assertIn("makeOfficeActor", setup)
        self.assertIn("atan2(-home.x, -home.z)", setup)
        self.assertIn("Float.pi - Float(index) * .pi / 2", setup)
        self.assertIn("SCNVector3(0, 0.76, 1.19)", section("buildWorkstation", "makeOfficeActor"))
        meeting = section("gatherForMeeting", "placeEveryoneAtHome")
        self.assertIn("let seat = guestSeats[agent]", meeting)
        self.assertIn("agent != scheduledAbsentAgent", meeting)
        self.assertIn("setSeated(agent, true)", meeting)
        self.assertIn("setSeated(agent, false)", meeting)
        self.assertIn("setSeated(agent, true)", section("returnEveryoneHome", "startClock"))

    def test_aquarium_is_separate_and_swims_only_while_visible(self):
        aquarium = section("buildAquarium", "buildSarahDesk")
        self.assertIn('aquarium.position = SCNVector3(0, 0, -8.97)', aquarium)
        self.assertIn("aquarium.addChildNode(window)", aquarium)
        self.assertIn("SCNAction.repeatForever", aquarium)
        self.assertIn("aquarium.isPaused = !visible", OFFICE)

    def test_native_agent_chat_is_preserved(self):
        self.assertIn('"AgentChatDesktopIcon"', OFFICE)
        self.assertIn('installAgentChatIcon(on: desktopScreen', section("buildSarahDesk", "addKeycaps"))
        self.assertIn('owner: .ethel', section("buildWorkstation", "makeOfficeActor"))


if __name__ == "__main__":
    unittest.main()
