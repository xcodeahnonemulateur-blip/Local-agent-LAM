"""Watch carousel integration checks; execute the pure Swift model when swift is installed."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
WATCH = (ROOT / "SarahIA/SarahiaWatch/SarahiaWatchApp.swift").read_text()
MODEL_MARKER = "// MARK: - Watch home carousel model"
PRESENTATION_MARKER = "// MARK: - Watch home carousel presentation"


class WatchCarouselContracts(unittest.TestCase):
    def test_existing_watch_routes_remain_real(self):
        for phrase in (
            "case .card(.translate): WatchListeningView(mode: .translate)",
            "case .card(.voice): WatchListeningView(mode: .voice)",
            "case .card(.piano): WatchPianoView()",
            "case .agents: WatchAgentsView()",
        ):
            self.assertIn(phrase, WATCH)
        self.assertIn("path.append(.card(card))", WATCH)

    def test_crown_swipe_and_accessibility(self):
        for phrase in (
            ".focusable()",
            ".focused($crownFocused)",
            "$crownPosition, from: 0.0, through:",
            "by: 1.0",
            "isHapticFeedbackEnabled: true",
            "abs(value.translation.width) > abs(value.translation.height)",
            ".accessibilityAdjustableAction",
            'accessibilityIdentifier("watch.carousel.reorder")',
            'accessibilityAction(named: Text("Monter"))',
            'accessibilityAction(named: Text("Descendre"))',
        ):
            self.assertIn(phrase, WATCH)

    def test_reorder_persists_but_swiping_is_not_usage(self):
        editor = WATCH.split("private struct WatchHomeOrderEditor", 1)[1]
        self.assertIn('AppStorage("lam.watch.carousel.manualOrder.v1")', WATCH)
        self.assertIn("savedOrder = WatchHomeCard.encode(order)", WATCH)
        self.assertIn("WatchHomeCard.ordered(manual: savedOrder, usage:", WATCH)
        self.assertIn("DragGesture(minimumDistance: 5, coordinateSpace: .global)", editor)
        self.assertIn("WatchHomeCard.dragTarget(index", editor)
        self.assertIn("save(updated)", editor)
        launch = WATCH.split("private func open(_ card: WatchHomeCard,", 1)[1].split("private struct WatchHomePanel", 1)[0]
        self.assertNotIn("Uses +=", WATCH.split("private func open(_ card: WatchHomeCard,", 1)[0])
        self.assertEqual(launch.count("Uses += 1"), 3)
        self.assertIn("path.append(.card(card))", launch)

    def test_crown_reaches_a_hard_stop_without_reordering_on_wake(self):
        self.assertIn("isContinuous: false", WATCH)
        self.assertIn("max(0, min(index, cards.count - 1))", WATCH)
        self.assertIn("select(selectedIndex + offset)", WATCH)
        wake = WATCH.split(".onChange(of: scenePhase) { _, phase in")[-1].split(".onChange(of: path)")[0]
        self.assertIn("crownFocused = true", wake)
        self.assertNotIn("refreshOrder", wake)

    @unittest.skipUnless(shutil.which("swift"), "Swift command line tool not installed")
    def test_swift_ordering_and_drag(self):
        model = WATCH[WATCH.index(MODEL_MARKER):WATCH.index(PRESENTATION_MARKER)]
        cases = """
        precondition(WatchHomeCard.ordered(manual: "", usage: [:]) == [.translate, .voice, .piano])
        precondition(WatchHomeCard.ordered(manual: "", usage: [.voice: 3, .piano: 3]) == [.voice, .piano, .translate])
        precondition(WatchHomeCard.ordered(manual: "piano,voice,translate", usage: [.translate: 100]) == [.piano, .voice, .translate])
        precondition(WatchHomeCard.ordered(manual: "unknown,piano,piano", usage: [.voice: 100]) == [.piano, .translate, .voice])
        precondition(WatchHomeCard.ordered(manual: "unknown", usage: [.piano: 3]) == [.piano, .translate, .voice])
        precondition(WatchHomeCard.moving([.translate, .voice, .piano], from: 2, to: 0) == [.piano, .translate, .voice])
        precondition(WatchHomeCard.moving([.translate, .voice, .piano], from: 0, to: 2) == [.voice, .piano, .translate])
        precondition(WatchHomeCard.moving([.translate, .voice, .piano], from: 0, to: -1) == [.translate, .voice, .piano])
        precondition(WatchHomeCard.encode([.voice, .translate, .piano]) == "voice,translate,piano")
        precondition(WatchHomeCard.dragTarget(1, translation: 101, stride: 36, count: 3) == 2)
        precondition(WatchHomeCard.dragTarget(1, translation: -101, stride: 36, count: 3) == 0)
        precondition(WatchHomeCard.dragTarget(1, translation: 5, stride: 36, count: 3) == 1)
        precondition(WatchHomeCard.dragTarget(1, translation: .nan, stride: 36, count: 3) == 1)
        """
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / "WatchCarousel.swift"
            script.write_text(model + "\n" + cases)
            result = subprocess.run(["swift", str(script)], capture_output=True, text=True, timeout=90)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
