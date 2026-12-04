"""Static regression checks for LAM's iPhone entry points."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "SarahIA" / "SarahIA"
BRIDGE = ROOT / "ios/SarayaDesktopBridge/Sources/SarayaDesktopBridge"


def portion(content, start, end):
    return content.split(start, 1)[1].split(end, 1)[0]


class EntryPointTests(unittest.TestCase):
    def test_voice_capture_requires_an_explicit_request(self):
        model = (APP / "ViewModels/ChatViewModel.swift").read_text()
        root = (APP / "ContentView.swift").read_text()
        self.assertIn("guard didRequestVoiceStart else { return }", model)
        self.assertEqual(model.count("startVoiceConversation()"), 2)
        self.assertNotIn('case "voice":', root)

    def test_delayed_microphone_permission_is_invalidated_by_both_stop_paths(self):
        paths = {
            "AppleSpeechRecognizer.swift": ("startListening(", "stopListening()", "stopListeningAndTranscribe("),
            "WhisperService.swift": ("startRecording(", "stopRecordingWithoutTranscription()", "stopRecordingAndTranscribe("),
        }
        for file, (start, *stops) in paths.items():
            source = (APP / "Services" / file).read_text()
            with self.subTest(file=file):
                starter = portion(source, "public func " + start, "\n    }")
                self.assertIn("let request = startRequestGeneration", starter)
                self.assertIn("self.startRequestGeneration == request", starter)
                for stop in stops:
                    self.assertIn("startRequestGeneration &+= 1",
                                  portion(source, "public func " + stop, "\n    }"))

    def test_desktop_row_opens_the_existing_scanner(self):
        settings = (APP / "Views/SettingsView.swift").read_text()
        pairing = (BRIDGE / "ConnectionSettingsView.swift").read_text()
        scanner = (BRIDGE / "QRScanner.swift").read_text()
        self.assertIn('icon: "desktopcomputer"', settings)
        self.assertIn('title: "Connexion Desktop"', settings)
        self.assertIn("openScannerOnArrival: true", settings)
        self.assertIn("State(initialValue: openScannerOnArrival)", pairing)
        self.assertIn("QRScanner { result in", pairing)
        self.assertIn('Button("Confirmer le jumelage")', pairing)
        self.assertIn("AppleRingReader", scanner)
        self.assertIn("OrbitCodeCodec", scanner)

    def test_alert_foreground_screen_is_not_coupled_to_banner_delivery(self):
        service = (APP / "Services/RedAlertService.swift").read_text()
        app = (APP / "SarahIAApp.swift").read_text()
        self.assertLess(service.index("YoanAlertPresenter.shared.receive(content.userInfo, opened: false)"),
                        service.index("UNUserNotificationCenter.current().add"))
        self.assertIn("UIApplication.shared.applicationState == .active", service)
        self.assertIn("Date().timeIntervalSince(event.received) > 180", app)
        self.assertIn('if type == "newsFlash", let current = event, current.isLocal, !current.isTest', app)

    def test_local_simulation_stays_distinct_from_real_alerts(self):
        app = (APP / "SarahIAApp.swift").read_text()
        self.assertIn('"yoanSimulation": true', app)
        self.assertIn("received: Date(), isTest: true", app)
        self.assertIn("FIN DE SIMULATION", app)
        self.assertIn("SIMULATION · AUCUN DANGER RÉEL", app)


if __name__ == "__main__":
    unittest.main()
