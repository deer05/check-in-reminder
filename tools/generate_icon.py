#!/usr/bin/env python3
"""Generate the 1024x1024 App icon using only Python's standard library.

The icon is a blue-to-teal gradient with a white circle and a teal check
mark. It has no alpha channel, as required for iOS marketing icons.
"""

from pathlib import Path
import math
import struct
import zlib

SIZE = 1024
SCALE = 1  # one sample per pixel; edges remain clean enough at icon size
OUTPUT = Path("CheckInReminder/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")


def blend(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def distance_to_segment(px, py, x1, y1, x2, y2):
    dx, dy = x2 - x1, y2 - y1
    length_sq = dx * dx + dy * dy
    t = 0.0 if length_sq == 0 else max(0.0, min(1.0, ((px - x1) * dx + (py - y1) * dy) / length_sq))
    return math.hypot(px - (x1 + t * dx), py - (y1 + t * dy))


def pixel(x, y, size):
    u, v = x / size, y / size
    # Diagonal blue-to-teal gradient.
    color = blend((37, 64, 170), (0, 166, 166), (u + v) / 2)

    # Soft lighter disc behind the main white circle.
    d = math.hypot(u - 0.5, v - 0.5)
    if d < 0.39:
        color = blend(color, (92, 202, 205), 0.35)
    if d < 0.325:
        color = (248, 251, 255)

    # Clock ticks at 12, 3, 6, and 9 o'clock, just inside the white disc.
    for angle in (0, math.pi / 2, math.pi, 3 * math.pi / 2):
        cx = 0.5 + 0.285 * math.sin(angle)
        cy = 0.5 - 0.285 * math.cos(angle)
        if math.hypot(u - cx, v - cy) < 0.016:
            color = (145, 181, 210)

    # Thick rounded check mark.
    check_distance = min(
        distance_to_segment(u, v, 0.345, 0.525, 0.465, 0.645),
        distance_to_segment(u, v, 0.465, 0.645, 0.685, 0.375),
    )
    if check_distance < 0.045:
        color = (0, 145, 150)
    return color


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def main():
    big = SIZE * SCALE
    rows = []
    for y in range(SIZE):
        row = bytearray([0])  # PNG filter type 0
        for x in range(SIZE):
            samples = [
                pixel(x * SCALE + dx, y * SCALE + dy, big)
                for dy in range(SCALE)
                for dx in range(SCALE)
            ]
            row.extend(round(sum(s[i] for s in samples) / len(samples)) for i in range(3))
        rows.append(bytes(row))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(b"".join(rows), 9))
    png += chunk(b"IEND", b"")
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(png)
    print(f"Generated {OUTPUT} ({len(png)} bytes)")


if __name__ == "__main__":
    main()
