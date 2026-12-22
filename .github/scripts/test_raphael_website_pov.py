#!/usr/bin/env python3
"""Source contract: website request, return to desk, actual monitor, native editor."""
from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[2] / "SarahIA/SarahIA"
office = (root / "Views/BureauOvaleView.swift").read_text()
chat = (root / "Views/ChatScreenView.swift").read_text()
vm = (root / "ViewModels/ChatViewModel.swift").read_text()

class RaphaelWebsitePOV(unittest.TestCase):
    def test_request_respects_vision_choice(self):
        route = vm.split("if opensWebsite {", 1)[1]
        self.assertLess(route.index("isShowingBureau = LAMModules.vision"),
                        route.index("bureauWebsiteRequest = BureauWebsiteRequest("))
        self.assertIn("isShowingWebsiteBuilder = true", route.split("if isShowingBureau {", 1)[1].split("withAnimation", 1)[0])
        self.assertIn("isShowingWebsiteBuilder = true", vm.split("func finishWebsiteHandoff", 1)[1])

    def test_camera_waits_until_raphael_returns(self):
        self.assertIn("onReturn: { [weak self] in self?.revealRaphaelMac(for: id) }", office)
        walk = office.split("private func visitSarah", 1)[1].split("private func gatherForMeeting", 1)[0]
        self.assertLess(walk.index("walk(along: outbound)"), walk.index("onReturn?()"))

    def test_camera_and_launcher_use_the_rendered_monitor(self):
        self.assertIn("raphaelMonitor = monitor", office)
        self.assertIn("raphaelDeskCamera.worldPosition = monitor.convertPosition(", office)
        self.assertIn('agent == .esther ? "Créer un site" : "Projets"', office)
        scene = office.split("private func revealRaphaelMac", 1)[1].split("private func restoreOfficeCamera", 1)[0]
        self.assertIn("UIAccessibility.isReduceMotionEnabled", scene)
        self.assertLess(scene.index("diffuse.contents = self.raphaelLauncherImage"),
                        scene.index("self.model.finishWebsiteHandoff(requestID)"))
        self.assertIn("self.model.bureauWebsiteRequest?.messageID == requestID", scene)

    def test_real_native_brief_opens_after_the_mac_and_can_return_to_chat(self):
        self.assertIn("websiteWorkspace(compact: false)", chat)
        self.assertEqual(chat.count("WebsiteBuilderFlowView(viewModel: viewModel"), 1)
        self.assertIn("if !visible {\n            restoreOfficeCamera()", office)
        self.assertIn("renderedOffice?.pointOfView = cameraNode", office)
        self.assertIn("completeWebsiteHandoffSoon(id)", office)

if __name__ == "__main__":
    unittest.main()
