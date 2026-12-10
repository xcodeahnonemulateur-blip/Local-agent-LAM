#!/usr/bin/env python3
"""Check both mode buttons and the production conversation drawer math."""
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2] / "SarahIA" / "SarahIA"
chat = (root / "Views/ChatScreenView.swift").read_text()
office = (root / "Views/BureauOvaleView.swift").read_text()
content = (root / "ContentView.swift").read_text()

assert chat.count("BureauOvaleView(viewModel:") == 1
assert "selectMode(showBureau: true)" in chat and "selectMode(showBureau: false)" in chat
assert "modeSwipeGesture" not in chat and "applyModeSwipe" not in chat
assert "onSwipeToChat" not in office and "speed.x < -240" not in office
assert "self.yaw = origin.yaw - Float(move.x)" in office and "gestures.onPinch" in office
assert "viewModel.openDrawer()" in chat and 'accessibilityIdentifier("sarah.menu.button")' in chat
assert "ConversationDrawerPanHost(" in content and "edgeOpenGesture" not in content
assert ".offset(x: -drawerOpeningSign * sidebarWidth * (1 - drawerProgress))" in content
assert 'layoutDirection == .rightToLeft ? -1 : 1' in content
assert 'openingSign: drawerOpeningSign' in content
assert 'pan.openingSign = openingSign' in content
assert 'let translation = (point.x - start.x) * openingSign' in content
assert 'if (point.x - start.x) * openingSign != horizontalTranslation' in content
assert "ZStack(alignment: .leading)" in content
assert "translation: translation - drawerLastTranslation" in content
assert "let drawerProgress = drawerDragProgress ?? viewModel.drawerProgress" in content
assert "case .changed:" in content and "case .cancelled, .failed:" in content
assert ".onChange(of: canDragConversationDrawer)" in content
assert "!viewModel.isShowingBureau && !isShowingSettings" in content
assert "if open && !viewModel.isDrawerOpen { KeyboardObserver.shared.dismiss() }" in content
assert "viewModel.isDrawerOpen && drawerDragProgress == nil" in content
assert "other.view is UIScrollView" in content
assert "final class DrawerPanRecognizer: UIGestureRecognizer" in content
assert "case .begin: state = .began" in content
assert "horizontalDistance >= 5" in content
assert "UIPanGestureRecognizer(target:" not in content
assert "viewModel.closeDrawer()" in content
assert "isUserInteractionEnabled = false" in content
assert "!viewModel.isDrawerOpen, drawerDragProgress == nil," in content
print("Chat/Vision button, SceneKit orbit, and interactive drawer wiring passed.")

first = "// MARK: - Conversation drawer gesture math"
last = "// MARK: - End conversation drawer gesture math"
production = content.split(first, 1)[1].split(last, 1)[0].strip()
cases = """
let width: CGFloat = 300
let half: CGFloat = 150
precondition(ConversationDrawerGestureMath.initialMotion(horizontal: 4, vertical: 1, open: false) == .waiting)
precondition(ConversationDrawerGestureMath.initialMotion(horizontal: 5, vertical: 1, open: false) == .begin)
precondition(ConversationDrawerGestureMath.initialMotion(horizontal: 1, vertical: 5, open: false) == .reject)
precondition(ConversationDrawerGestureMath.initialMotion(horizontal: -5, vertical: 1, open: false) == .reject)
precondition(ConversationDrawerGestureMath.initialMotion(horizontal: -5, vertical: 1, open: true) == .begin)
let mini = ConversationDrawerGestureMath.progress(from: 0, translation: 5, width: width)
precondition(mini > 0 && mini < 0.25)
precondition(!ConversationDrawerGestureMath.shouldOpen(from: mini, translation: 0, velocity: 0, width: width, cancelled: false))
precondition(ConversationDrawerGestureMath.canBegin(horizontal: 200, vertical: 20, open: false))
precondition(!ConversationDrawerGestureMath.canBegin(horizontal: -200, vertical: 20, open: false))
precondition(!ConversationDrawerGestureMath.canBegin(horizontal: -20, vertical: 200, open: false))
precondition(!ConversationDrawerGestureMath.canBegin(horizontal: -90, vertical: 65, open: false))
precondition(ConversationDrawerGestureMath.canBegin(horizontal: -180, vertical: -35, open: true))
precondition(ConversationDrawerGestureMath.progress(from: 0, translation: half, width: width) == 0.5)
precondition(ConversationDrawerGestureMath.progress(from: 1, translation: -half, width: width) == 0.5)
precondition(ConversationDrawerGestureMath.progress(from: 0, translation: 75, width: width) == 0.25)
precondition(ConversationDrawerGestureMath.progress(from: 0, translation: 500, width: width) == 1)
precondition(ConversationDrawerGestureMath.progress(from: 0, translation: -500, width: width) == 0)
precondition(ConversationDrawerGestureMath.progress(from: 1, translation: -half, width: 0) == 1)
precondition(ConversationDrawerGestureMath.shouldOpen(from: 0, translation: half, velocity: 0, width: width, cancelled: false))
precondition(!ConversationDrawerGestureMath.shouldOpen(from: 0, translation: 75, velocity: 0, width: width, cancelled: false))
precondition(ConversationDrawerGestureMath.shouldOpen(from: 0, translation: 75, velocity: 800, width: width, cancelled: false))
precondition(!ConversationDrawerGestureMath.shouldOpen(from: 1, translation: -100, velocity: -800, width: width, cancelled: false))
precondition(!ConversationDrawerGestureMath.shouldOpen(from: 0, translation: 290, velocity: 800, width: width, cancelled: true))
precondition(ConversationDrawerGestureMath.shouldOpen(from: 1, translation: -290, velocity: -800, width: width, cancelled: true))
for i in 0...100 {
    let fraction = CGFloat(i) / 100
    let opening = ConversationDrawerGestureMath.progress(from: 0, translation: width * fraction, width: width)
    let closing = ConversationDrawerGestureMath.progress(from: 1, translation: -width * fraction, width: width)
    precondition(abs(opening - fraction) < 0.0001)
    precondition(abs(closing - (1 - fraction)) < 0.0001)
}
// A single touch returns smoothly without a dead zone after an overshoot at either end.
var dragging = ConversationDrawerGestureMath.progress(from: 0, translation: 600, width: width)
dragging = ConversationDrawerGestureMath.progress(from: dragging, translation: -60, width: width)
precondition(abs(dragging - 0.8) < 0.0001)
dragging = ConversationDrawerGestureMath.progress(from: dragging, translation: -500, width: width)
dragging = ConversationDrawerGestureMath.progress(from: dragging, translation: 60, width: width)
precondition(abs(dragging - 0.2) < 0.0001)
print("26 drawer cases including five-point start, reversal, and 101 positions each way passed.")
"""
swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift required for production gesture math (source wiring passed).")
with tempfile.TemporaryDirectory() as work:
    src = Path(work) / "Drawer.swift"
    src.write_text("import Foundation\n" + production + "\n" + cases)
    subprocess.run([swift, str(src)], check=True)
