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
        self.assertNotIn("meetingEnd = nil", hidden)
        self.assertIn("meetingNeedsReconcile = meetingEnd != nil", hidden)
        self.assertIn("guard isVisible, clock == nil", OFFICE)

    def test_returning_to_vision_uses_wall_time_not_a_new_entrance(self):
        update = section(OFFICE, "func update() {", "private func shortText(")
        entrance = section(OFFICE, "private func gatherForMeeting(", "private func placeEveryoneAtHome()")
        self.assertIn("end.timeIntervalSince(now)", update)
        self.assertIn("meetingEnd != end || meetingNeedsReconcile", update)
        self.assertIn("gatherForMeeting(elapsed: elapsedSeconds)", update)
        self.assertIn("guard completedSteps < path.count else", entrance)
        self.assertIn("actor.position = seat", entrance)
        self.assertIn("path.dropFirst(completedSteps + 1)", entrance)
        self.assertIn("from.x + (to.x - from.x) * fraction", entrance)

    def test_meeting_ended_offscreen_skips_the_return_animation(self):
        update = section(OFFICE, "func update() {", "private func shortText(")
        self.assertIn("meetingEnd != nil && currentMeetingEnd == nil", update)
        self.assertIn("let endedOffscreen = !isVisible || meetingNeedsReconcile", update)
        self.assertIn("if endedOffscreen { placeEveryoneAtHome() }", update)

    def test_chat_and_vision_share_one_live_brief_instance(self):
        main = section(CHAT, "public var body: some View {", "private var modernBackground")
        wizard = section(CHAT, "private struct WebsiteBuilderFlowView", "private struct WebsiteChoice")
        self.assertEqual(main.count("WebsiteBuilderFlowView(viewModel: viewModel"), 1)
        self.assertIn("websiteWorkspace(compact: false)", main)
        self.assertIn("inVision: viewModel.isShowingBureau", main)
        self.assertNotIn(".sheet(isPresented: $viewModel.isShowingWebsiteBuilder)", main)
        self.assertIn("let inVision: Bool", wizard)
        self.assertIn("@State private var step = 0", wizard)
        self.assertIn("questionContent", wizard)
        self.assertEqual(wizard.count("viewModel.completeWebsiteBrief(brief)"), 1)

    def test_vision_developer_mac_uses_real_chat_result(self):
        card = section(CHAT, "private var websiteActivity: Message?", "private var powderRose:")
        self.assertIn("viewModel.messages.last", card)
        self.assertIn("ChatBubbleView(message: activity", card)
        self.assertIn("isShowingVAICodingStudio = true", card)
        self.assertIn('"Mac de Raphaël"', CHAT)
        self.assertIn("let isRaphael = agent == .esther", OFFICE)
        self.assertIn('"raphael.workstation.mac"', OFFICE)
        self.assertIn("if agent == .yohan { addYohanTranslationKit", OFFICE)
        self.assertIn('"yohan.workstation.headphones"', OFFICE)

    def test_each_agent_has_a_desktop_and_defined_limbs(self):
        self.assertIn("buildWorkstation(for: agent", OFFICE)
        station = section(OFFICE, "private func buildWorkstation(", "private func makeRobot(")
        self.assertIn("let desktop = makeDesktopScreen(for: agent)", station)
        self.assertIn("texturePlate(desktop,", station)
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
