#!/usr/bin/env python3
"""Check launcher geometry in LAM's actual SceneKit source, without the 3D camera/render."""
import re
from pathlib import Path

root = Path(__file__).resolve().parents[2]
source = (root / "SarahIA/SarahIA/Views/BureauOvaleView.swift").read_text()
fn = source.split("private func installAgentChatIcon(on desktop:", 1)[1].split("///", 1)[0]
scale = re.search(r"width: width \* ([0-9.]+), height: height \* ([0-9.]+), z: ([0-9.]+)", fn)
x = re.search(r"icon\.position\.x = -Float\(width\) \* ([0-9.]+)", fn)
y = re.search(r"icon\.position\.y = Float\(height\) \* ([0-9.]+)", fn)
assert scale and x and y
sx, sy, depth = map(float, scale.groups())
cx, cy = 0.5 - float(x[1]), 0.5 - float(y[1])
left, right, top, bottom = cx - sx / 2, cx + sx / 2, cy - sy / 2, cy + sy / 2
assert 0.02 <= left < right <= 0.98 and 0.02 <= top < bottom <= 0.98
assert 0.18 <= sx <= 0.28 and 0.28 <= sy <= 0.44 and 0 < depth < 0.02
screens = re.findall(r"installAgentChatIcon\(on: (\w+), width: ([0-9.]+), height: ([0-9.]+), owner: \.(sarah|ethel)\)",source)
assert sorted(owner for _, _, _, owner in screens) == ["ethel","sarah","sarah"]
for node,w,h,owner in screens:
    aspect = float(w)*sx/(float(h)*sy)
    assert 0.88 <= aspect <= 1.15, f"Launcher texture visibly distorted for {owner}:{node} ({aspect:.2f})"
    print(f"PASS {owner} {node}: icon plane {sx:.0%} by {sy:.0%}; in-bounds; aspect {aspect:.2f}")
assert 'option: [.categoryBitMask' in source or '.categoryBitMask: Self.agentChatHitCategory' in source
