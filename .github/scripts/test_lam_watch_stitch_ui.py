"""Source contracts for the native Watch refit; this is not device or SDK QA."""
import pathlib
import unittest

SOURCE = (pathlib.Path(__file__).resolve().parents[2] /
          "SarahIA/SarahiaWatch/SarahiaWatchApp.swift").read_text()


def section(first, last):
    return SOURCE.split(first, 1)[1].split(last, 1)[0]


class WatchStitchSourceTests(unittest.TestCase):
    def test_existing_reorder_actions_and_persistence(self):
        order = section("private struct WatchHomeOrderEditor", "private enum ListeningMode")
        for contract in ('"watch.carousel.reorder.done"', 'Text("Monter")',
                         'Text("Descendre")', "DragGesture(minimumDistance:",
                         "save(updated)"):
            self.assertIn(contract, order)

    def test_stop_is_pinned_outside_scroll_in_both_sessions(self):
        sarah = section("private struct WatchListeningView", "private var capturing")
        translate = section("private var translatePanel", "private func languagePill")
        for session in (sarah, translate):
            self.assertIn("ScrollView {", session)
            self.assertRegex(session, r"(?m)^\s*\}\n\s*recordingControl\(accent:")
            self.assertEqual(session.count("statusLine"), 1)
        self.assertIn("if canStop { link.stop() }", SOURCE)
        self.assertIn('Label(canStop ? "Arrêter" : "Démarrer"', SOURCE)

    def test_connected_mic_and_honest_language_and_agent_controls(self):
        self.assertIn('link.activeMode == mode.rawValue && link.isMicCapturing && link.reachable', SOURCE)
        pills = section("private func languagePill", "struct WatchPianoExercise")
        self.assertNotIn("Button", pills)
        agents = section("private struct WatchAgentsView", "/// WatchConnectivity")
        for agent in ("Sarah", "Yohan", "Tom", "Raphaël"):
            self.assertIn(f'agent("{agent}"', agents)
        self.assertNotIn("Button", agents)

    def test_piano_uses_real_lesson_and_transport(self):
        piano = section("private struct WatchPianoView", "private struct WatchPianoLesson")
        for contract in ("lesson.index + 1", "lesson.pitches.count", "lesson.target",
                         "link.beginPiano()", "link.stopPiano()", "link.connectPiano()"):
            self.assertIn(contract, piano)


if __name__ == "__main__":
    unittest.main()
