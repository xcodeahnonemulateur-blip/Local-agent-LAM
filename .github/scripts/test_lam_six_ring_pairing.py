"""Static checks for routing and safety; device tests live in SarayaDesktopBridge."""
from pathlib import Path
import unittest

BRIDGE = Path(__file__).resolve().parents[2] / "ios/SarayaDesktopBridge/Sources/SarayaDesktopBridge"
MODEL = (BRIDGE / "ConnectionModel.swift").read_text()
VIEW = (BRIDGE / "ConnectionSettingsView.swift").read_text()


class SixRingPairingTests(unittest.TestCase):
    def test_only_the_six_ring_camera_result_autopairs(self):
        self.assertIn("case .success(.apple(let seed)): Task { await model.pairFromSixRingScan(seed) }", VIEW)
        self.assertIn("case .success(.legacyQR(let text)): model.scan(text)", VIEW)
        self.assertIn('Button("Confirmer le jumelage")', VIEW)
        self.assertEqual(MODEL.count("func pairFromSixRingScan"), 1)

    def test_auto_pair_uses_a_verified_invitation(self):
        route = MODEL.split("func pairFromSixRingScan", 1)[1].split("private func requirePairingCurrent", 1)[0]
        self.assertIn("findSixRingInvitation(seed, scanID: scanID)", route)
        self.assertIn("completePairing(verified, roundScan: scanID)", route)
        self.assertIn("guard response.proof == expected", MODEL)
        self.assertIn("validateSixRingIdentity(verified, desktopID: id, fingerprint: pin)", MODEL)

    def test_stopping_invalidates_inflight_pairing_and_transfer_stays_separate(self):
        self.assertIn("public func stop() {\n        roundScanID = nil", MODEL)
        self.assertIn("if let scanID, roundScanID != scanID { throw CancellationError() }", MODEL)
        self.assertIn("if phase == .background { model.stop() }", VIEW)
        self.assertIn("guard accepted else", MODEL)
        self.assertIn("await model.respondToSync(accepted: true)", VIEW)


if __name__ == "__main__":
    unittest.main()
