"""make_icons.py: the installed app's icons, icons/icon-192.png and icons/icon-512.png
(specs/mac-visual-mobile.md, step 9). Run once, from anywhere, as /usr/bin/python3 -I; the output is
committed, and the server only reads it.

A sidebar beside three lines, the page's own shape, on black to the edges. Everything drawn sits in
the middle half, inside the 80% circle a maskable icon keeps, so one file serves both purposes.
Standard library only: the PNG is written by hand, 8-bit RGB, one filter byte per row.
"""
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
SIZES = (192, 512)
BACKGROUND = (0x00, 0x00, 0x00)        # the dark page's --bg
SIDEBAR = (0x5A, 0xA2, 0xFF)           # its --front-bar
LINE = (0xFF, 0xFF, 0xFF)              # its --fg
# (x0, y0, x1, y1, color) as shares of the side.
SHAPES = (
    (0.25, 0.25, 0.40, 0.75, SIDEBAR),
    (0.46, 0.30, 0.75, 0.37, LINE),
    (0.46, 0.465, 0.75, 0.535, LINE),
    (0.46, 0.63, 0.68, 0.70, LINE),
)


def pixels(size):
    """The icon's rows, each a list of (r, g, b)."""
    rows = [[BACKGROUND] * size for _ in range(size)]
    for x0, y0, x1, y1, color in SHAPES:
        for y in range(round(y0 * size), round(y1 * size)):
            for x in range(round(x0 * size), round(x1 * size)):
                rows[y][x] = color
    return rows


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def png(size):
    raw = b"".join(b"\0" + bytes(c for p in row for c in p) for row in pixels(size))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


def main():
    folder = os.path.join(HERE, "icons")
    os.makedirs(folder, exist_ok=True)
    for size in SIZES:
        with open(os.path.join(folder, "icon-%d.png" % size), "wb") as f:
            f.write(png(size))


if __name__ == "__main__":
    main()
