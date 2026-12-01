#!/usr/bin/env python3
"""Generate the opaque, high contrast watch icon; no third-party dependency."""
import math
import pathlib
import struct
import zlib

SIZE = 1024
BG = (8, 77, 222)
FG = (255, 255, 255)
mask = bytearray(SIZE * SIZE)
# A broad white infinity mark with rounded ends inside the circular watch crop.
for step in range(1200):
    t = step * 2 * math.pi / 1200
    cx = 512 + 310 * math.sin(t)
    cy = 512 + 152 * math.sin(2 * t)
    for y in range(max(0, int(cy - 57)), min(SIZE, int(cy + 58))):
        for x in range(max(0, int(cx - 57)), min(SIZE, int(cx + 58))):
            a = max(0, min(255, int((57 - math.hypot(x - cx, y - cy)) * 255)))
            i = y * SIZE + x
            if a > mask[i]:
                mask[i] = a

pixels = bytearray()
palette = [bytes(round(b + (f - b) * a / 255) for b, f in zip(BG, FG)) for a in range(256)]
for y in range(SIZE):
    pixels.append(0)
    for a in mask[y * SIZE:(y + 1) * SIZE]:
        pixels.extend(palette[a])

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(pixels, 9)) + chunk(b"IEND", b"")
path = pathlib.Path(__file__).resolve().parents[1] / "SarahIA/SarahiaWatch/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
path.write_bytes(png)
print(f"Watch icon: {path.name}, {SIZE}x{SIZE}, opaque RGB, {len(png)} bytes")
