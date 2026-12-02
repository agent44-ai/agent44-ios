#!/usr/bin/env python3
"""Rasterizes wave.svg (rounded rects and two arcs, nothing else) to PNGs, so the SDKs
that can't draw SVG without a new dependency ship the same hand as images.

  python3 wave_png.py <out dir>   writes wave.png, wave@2x.png, wave@3x.png (32, 64, 96 px)
"""
import math, os, struct, sys, zlib

COLOR = (0xF5, 0xB6, 0x3A)
HAND_ROT = (-16, 16, 17)  # degrees, pivot
# x, y, w, h, rx, extra rotation (degrees, pivot) or None
RECTS = [
    (10, 6, 3.6, 14, 1.8, None),
    (14, 3.5, 3.6, 15, 1.8, None),
    (18, 4.5, 3.6, 14, 1.8, None),
    (22, 8, 3.4, 11, 1.7, None),
    (10, 12.5, 15.4, 14, 6, None),
    (8, 14, 3.6, 10, 1.8, (-40, 9.8, 21.5)),
]
# start, end, radius, sweep flag (SVG arc, small arc), stroke width
ARCS = [((26.6, 3), (29.6, 7.3), 7, 1), ((5, 28.6), (2, 24.4), 7, 1)]
STROKE = 1.5


def unrotate(px, py, rot):
    deg, cx, cy = rot
    a = math.radians(-deg)
    dx, dy = px - cx, py - cy
    return cx + dx * math.cos(a) - dy * math.sin(a), cy + dx * math.sin(a) + dy * math.cos(a)


def in_rrect(px, py, x, y, w, h, r):
    qx = abs(px - (x + w / 2)) - (w / 2 - r)
    qy = abs(py - (y + h / 2)) - (h / 2 - r)
    return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) <= r


def arc_center(p0, p1, r, sweep):
    mx, my = (p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    d = math.hypot(dx, dy)
    h = math.sqrt(max(r * r - (d / 2) ** 2, 0))
    # Small arc with sweep 1 (clockwise in screen space): centre to the right of p0→p1.
    s = 1 if sweep else -1
    return mx - s * h * dy / d, my + s * h * dx / d


def on_arc(px, py, p0, p1, r, sweep):
    cx, cy = arc_center(p0, p1, r, sweep)
    if abs(math.hypot(px - cx, py - cy) - r) > STROKE / 2:
        # Round caps at both ends.
        return math.hypot(px - p0[0], py - p0[1]) <= STROKE / 2 or math.hypot(px - p1[0], py - p1[1]) <= STROKE / 2
    a0 = math.atan2(p0[1] - cy, p0[0] - cx)
    a1 = math.atan2(p1[1] - cy, p1[0] - cx)
    a = math.atan2(py - cy, px - cx)
    span = (a1 - a0) % (2 * math.pi)
    return (a - a0) % (2 * math.pi) <= span


def inside(px, py):
    hx, hy = unrotate(px, py, HAND_ROT)
    for x, y, w, h, r, rot in RECTS:
        qx, qy = unrotate(hx, hy, rot) if rot else (hx, hy)
        if in_rrect(qx, qy, x, y, w, h, r):
            return True
    return any(on_arc(px, py, *arc) for arc in ARCS)


def png(path, size):
    n = 4
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            hits = sum(
                inside((x + (i + 0.5) / n) * 32 / size, (y + (j + 0.5) / n) * 32 / size) for i in range(n) for j in range(n)
            )
            rows += bytes((*COLOR, round(255 * hits / (n * n))))

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xFFFFFFFF)

    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0)))
        f.write(chunk(b'IDAT', zlib.compress(bytes(rows), 9)) + chunk(b'IEND', b''))


if __name__ == '__main__':
    out = sys.argv[1]
    for name, size in (('wave.png', 32), ('wave@2x.png', 64), ('wave@3x.png', 96)):
        png(os.path.join(out, name), size)
