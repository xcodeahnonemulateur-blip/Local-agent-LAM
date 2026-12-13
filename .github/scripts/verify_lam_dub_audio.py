"""Decode original and mixed MP4; verify original-tone ducking AND a voice track."""
from array import array
import math
from pathlib import Path
import subprocess
import sys

RATE = 16000
TONE = 523.25


def pcm(path):
    raw = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-vn",
                                   "-f", "f32le", "-ac", "1", "-ar", str(RATE), "-"])
    return array("f", raw)


def measure(samples, start, end):
    y = samples[round(start * RATE):round(end * RATE)]
    assert len(y) >= RATE * 0.15
    omega = 2 * math.pi * TONE / RATE
    co = sum(v * math.cos(omega * n) for n, v in enumerate(y)) * 2 / len(y)
    si = sum(v * math.sin(omega * n) for n, v in enumerate(y)) * 2 / len(y)
    tone = math.hypot(co, si)
    signal = sum(v * v for v in y) / len(y)
    return tone, math.sqrt(max(0.0, signal - tone * tone / 2))


if __name__ == "__main__":
    assert len(sys.argv) == 3 and all(Path(target).is_file() for target in sys.argv[1:])
    original, dub = map(pcm, sys.argv[1:])
    assert abs(len(dub) - 10 * RATE) < 0.15 * RATE, "Export was truncated"
    outside = [(0.8, 1.5), (4.3, 5.2), (8.5, 9.3)]
    voiced = [(2.13, 2.45), (6.12, 6.30)]
    for start, end in outside:
        base, _ = measure(original, start, end)
        tone, noise = measure(dub, start, end)
        assert base * 0.78 < tone < base * 1.25, ("Original must return", start, base, tone)
    for start, end in voiced:
        base, base_noise = measure(original, start, end)
        tone, residual = measure(dub, start, end)
        assert tone < base * 0.50, ("Original was not ducked", start, base, tone)
        assert residual > max(0.003, base_noise * 3), ("French speech missing", start, residual)
    print("Both French voice intervals carry audio; original tone attenuated and restored outside them.")
