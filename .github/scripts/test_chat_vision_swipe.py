#!/usr/bin/env python3
"""Exercise the actual production swipe classifier with Swift."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "SarahIA/SarahIA/Views/ChatScreenView.swift").read_text()
assert source.count("BureauOvaleView(viewModel:") == 1
assert source.index(".simultaneousGesture(modeSwipeGesture(fromBureau: false))") < source.index(".safeAreaInset(edge: .bottom")
office = (root / "SarahIA/SarahIA/Views/BureauOvaleView.swift").read_text()
assert "speed.x < -240" in office and "self.yaw = origin.yaw" in office
assert "selectMode(showBureau: true)" in source and "selectMode(showBureau: false)" in source
match = re.search(r"static func swipeDestination\([\s\S]*?\n    \}", source)
assert match, "Could not find the production swipe classifier"
function = match.group(0).replace("static func", "func", 1)
cases = """
precondition(swipeDestination(startX: 80, dx: 100, dy: 10, showingBureau: false) == true)
precondition(swipeDestination(startX: 80, dx: -100, dy: 10, showingBureau: true) == false)
precondition(swipeDestination(startX: 80, dx: 100, dy: 10, showingBureau: true) == nil)
precondition(swipeDestination(startX: 80, dx: -100, dy: 10, showingBureau: false) == nil)
precondition(swipeDestination(startX: 18, dx: 120, dy: 0, showingBureau: false) == nil)
precondition(swipeDestination(startX: 24, dx: 80, dy: 0, showingBureau: false) == nil)
precondition(swipeDestination(startX: 75, dx: 53, dy: 0, showingBureau: false) == nil)
precondition(swipeDestination(startX: 75, dx: 54, dy: 0, showingBureau: false) == true)
precondition(swipeDestination(startX: 75, dx: -110, dy: 100, showingBureau: true) == nil)
precondition(swipeDestination(startX: 75, dx: 70, dy: 100, showingBureau: false) == nil)
precondition(swipeDestination(startX: 75, dx: 80, dy: -62, showingBureau: false) == nil)
var showing = false
for index in 0..<100 {
    let expected = index.isMultiple(of: 2)
    guard let next = swipeDestination(startX: 100, dx: expected ? 96 : -96, dy: 8, showingBureau: showing) else {
        fatalError("Repeated deliberate swipe was lost")
    }
    precondition(next == expected)
    showing = next
}
print("11 gesture cases and 100 alternating swipes passed")
"""
with tempfile.TemporaryDirectory() as work:
    src = Path(work) / "Swipe.swift"
    src.write_text("import Foundation\n" + function + "\n" + cases)
    subprocess.run(["swift", str(src)], check=True)
