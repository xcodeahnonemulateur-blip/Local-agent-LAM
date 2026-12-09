#!/usr/bin/env python3
"""Check the real Yoann handoff, monitor camera and result wiring."""
from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
office = (root / "Views/BureauOvaleView.swift").read_text()
chat = (root / "Views/ChatScreenView.swift").read_text()
vm = (root / "ViewModels/ChatViewModel.swift").read_text()

class YohanMonitorPOV(unittest.TestCase):
    def test_return_to_seat_before_reveal(self):
        visit = office.split("private func visitSarah", 1)[1].split("private func gatherForMeeting", 1)[0]
        self.assertLess(visit.index("walk(along: outbound)"), visit.index("onReturn?()"))
        path = office.split("private func updateYohanDeskSequence", 1)[1].split("private func makeYohanTranslationScreen", 1)[0]
        self.assertIn("visitSarah(agent: .yohan", path)
        self.assertIn("onReturn: { arrive() }", path)

    def test_pov_uses_seat_then_actual_monitor(self):
        camera = office.split("private func revealYohanMonitor", 1)[1].split("private func renderYohanTranslation", 1)[0]
        self.assertIn("view.pointOfView = yohanDeskCamera", camera)
        self.assertIn("let monitor = yohanMonitor", camera)
        self.assertLess(camera.index("1.29"), camera.index("0.59"))
        self.assertIn("yohanDeskCamera.worldOrientation = monitor.worldOrientation", camera)
        self.assertIn("UIAccessibility.isReduceMotionEnabled", camera)
        self.assertIn("self.model.activeYohanDeskCall?.id == id", camera)

    def test_translation_output_is_bound_to_real_agent_reply(self):
        self.assertIn("call.deskInput = bare", vm)
        self.assertIn("current.deskOutput = result.spoken", vm)
        self.assertIn('monitor.name = "yohan.workstation.mac"', office)
        self.assertIn("yohanScreenMaterial = screen.geometry?.firstMaterial", office)
        self.assertIn("yohanScreenMaterial?.diffuse.contents = image", office)
        self.assertIn("output: call.deskDisplay", office)
        self.assertIn("renderYohanTranslation(call)", office)

    def test_remote_and_non_vision_calls_do_not_take_camera(self):
        presentation = vm.split("var activeYohanDeskCall", 1)[1].split("func officeEvent", 1)[0]
        self.assertIn("isShowingBureau", presentation)
        self.assertIn("!call.remote", presentation)
        self.assertIn("call.id != dismissedYohanDeskID", presentation)
        self.assertNotIn("startVoiceConversation", presentation)
        self.assertNotIn("startListening", presentation)

    def test_back_keeps_chat_result_and_restores_office_camera(self):
        self.assertIn("viewModel.closeYohanDesk()", chat)
        dismiss = vm.split("func closeYohanDesk", 1)[1].split("func officeEvent", 1)[0]
        self.assertNotIn("bureauAgentCall = nil", dismiss)
        reset = office.split("private func restoreYohanDesk", 1)[1].split("private func restoreOfficeCamera", 1)[0]
        self.assertIn("renderedOffice?.pointOfView = cameraNode", reset)
        self.assertIn("yohanScreenMaterial?.diffuse.contents = image", reset)
        self.assertIn("renderedOffice?.accessibilityValue = input +", office)

if __name__ == "__main__":
    unittest.main()
