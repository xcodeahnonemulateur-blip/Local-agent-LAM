"""Audit negative control channels as well as added speech, not just track count."""
from array import array
from math import sqrt
from pathlib import Path
import subprocess
import sys

parent = Path(sys.argv[1])
rate = 8000


def decode(path):
    raw = subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", "-i", str(path),
                                   "-vn", "-f", "s16le", "-ac", "1", "-ar", str(rate), "pipe:1"])
    return array("h", raw)


source = decode(parent / "synthetic-input.mp4")
mixed = decode(parent / "verified-dub.mp4")
assert abs(len(source) - len(mixed)) < rate // 8
for at in [3, 14, 26, 46, 66]:
    start = int((at - 0.10) * rate)
    end = int((at + 2.8) * rate)
    x = source[start:end]
    en_x = sum(z * z for z in x)
    assert en_x > 0
    best = None
    for lag in range(-160, 161, 8):
        y = mixed[start + lag:end + lag]
        en_y = sum(z * z for z in y)
        if not en_y:
            continue
        cross = sum(a * b for a, b in zip(x, y))
        cand = (cross / sqrt(en_x * en_y), sqrt(en_y / en_x), lag)
        if best is None or cand[0] > best[0]:
            best = cand
    assert best is not None, f"silent mix at {at}s"
    print(f"{at}s corr={best[0]:.3f} gain={best[1]:.3f} lag={best[2]}")
    if at in (3, 14):
        assert best[0] >= 0.90 and 0.83 <= best[1] <= 1.18, f"control audio changed at {at}s: {best}"
    else:
        assert best[0] <= 0.85, f"no measurable voiceover at {at}s: {best}"
