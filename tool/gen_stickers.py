#    ByteChat
#    Copyright (C) 2026 Saurabh Kumar Yadav
#
#    This program is free software: you can redistribute it and/or modify
#    it under the terms of the GNU General Public License as published by
#    the Free Software Foundation, either version 3 of the License, or
#    (at your option) any later version.
#
#    This program is distributed in the hope that it will be useful,
#    but WITHOUT ANY WARRANTY; without even the implied warranty of
#    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#    GNU General Public License for more details.
#
#    You should have received a copy of the GNU General Public License
#    along with this program.  If not, see <https://www.gnu.org/licenses/>.

"""Draws the built-in sticker pack and writes lib/utils/sticker_art.dart.

Stickers are 24x24 grids of palette *roles*, not colours, so every skin
recolours them: one character per pixel.

    .  transparent        a  accent        b  accentAlt
    i  ink                d  inkDim        r  danger
    y  warn               g  ok
    w  always light       n  always dark

Ink flips with the skin: light on dark themes, dark on the paper theme. So
anything that must stay light whatever the theme — a shine, a tear, the white
of an eye — is `w`, and anything that must stay dark — a pupil, a frown — is
`n`. A white body is filled with `w` and given an `i` outline: on a dark
skin the two are the same colour and the outline disappears, and on a light
one the outline is what stops the body vanishing into the background.

Only a sticker's name crosses the wire. The art ships with the app, which is
why a sticker costs a few bytes and can go over radio.

    python3 tool/gen_stickers.py                write the Dart file
    python3 tool/gen_stickers.py --preview DIR  also write PNG sheets to DIR
"""

import math
import os
import struct
import sys
import zlib

N = 24
ROLES = set(".abidrygwn")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "lib", "utils", "sticker_art.dart")


class Canvas:
    def __init__(self, rows=None):
        self.g = [["."] * N for _ in range(N)]
        if rows:
            self.paste(rows)

    def copy(self):
        c = Canvas()
        c.g = [row[:] for row in self.g]
        return c

    def px(self, x, y, c):
        if 0 <= x < N and 0 <= y < N:
            self.g[y][x] = c

    def rect(self, x, y, w, h, c):
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.px(xx, yy, c)

    def ellipse(self, cx, cy, rx, ry, c):
        for y in range(N):
            for x in range(N):
                if ((x + 0.5 - cx) / rx) ** 2 + ((y + 0.5 - cy) / ry) ** 2 <= 1:
                    self.px(x, y, c)

    def polygon(self, points, c):
        for y in range(N):
            sy = y + 0.5
            hits = []
            for i in range(len(points)):
                x1, y1 = points[i]
                x2, y2 = points[(i + 1) % len(points)]
                if (y1 <= sy < y2) or (y2 <= sy < y1):
                    hits.append(x1 + (sy - y1) / (y2 - y1) * (x2 - x1))
            hits.sort()
            for i in range(0, len(hits) - 1, 2):
                for x in range(N):
                    if hits[i] <= x + 0.5 <= hits[i + 1]:
                        self.px(x, y, c)

    def paste(self, rows, x0=0, y0=0, skip="."):
        rows = [r.strip() for r in rows.strip().splitlines()]
        for y, row in enumerate(rows):
            for x, ch in enumerate(row):
                if ch != skip:
                    self.px(x0 + x, y0 + y, ch)

    def shifted(self, dx, dy):
        c = Canvas()
        for y in range(N):
            for x in range(N):
                if self.g[y][x] != ".":
                    c.px(x + dx, y + dy, self.g[y][x])
        return c

    def mirrored(self):
        c = Canvas()
        c.g = [row[::-1] for row in self.g]
        return c

    def rotated180(self):
        c = Canvas()
        c.g = [row[::-1] for row in self.g[::-1]]
        return c

    def outlined(self, fill="w", line="i"):
        """Edges of every `fill` region become `line`."""
        c = self.copy()
        for y in range(N):
            for x in range(N):
                if self.g[y][x] != fill:
                    continue
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    xx, yy = x + dx, y + dy
                    if not (0 <= xx < N and 0 <= yy < N) or self.g[yy][xx] == ".":
                        c.g[y][x] = line
                        break
        return c

    def eroded(self):
        """One pixel off every edge: the same shape, a size smaller."""
        c = self.copy()
        for y in range(N):
            for x in range(N):
                if self.g[y][x] == ".":
                    continue
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    xx, yy = x + dx, y + dy
                    if not (0 <= xx < N and 0 <= yy < N) or self.g[yy][xx] == ".":
                        c.g[y][x] = "."
                        break
        return c

    def text(self, x, y, s, c, sx=1, sy=1, gap=1):
        for ch in s:
            glyph = FONT[ch]
            for gy, row in enumerate(glyph):
                for gx, bit in enumerate(row):
                    if bit == "#":
                        self.rect(x + gx * sx, y + gy * sy, sx, sy, c)
            x += len(glyph[0]) * sx + gap

    def rows(self):
        return ["".join(r) for r in self.g]


# A 5x7 face, drawn at 1x2 for the text stickers: tall, narrow, terminal-ish.
FONT = {
    # The hook at top right is what keeps a tall G from reading as a 6.
    "G": [".###.", "#...#", "#....", "#..##", "#...#", "#...#", ".###."],
    "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
    "C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
    "K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
    "B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
    "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
    "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
    "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
    "Z": ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
}
SMALL_Z = ["####", "..#.", ".#..", "####"]


def text_sticker(word, colour):
    """A word in the tall face with a drop shadow, typed out on a loop.

    The first frames hold the whole word, so the still frame — what shows
    with animations off — is always the complete word. A blinking cursor was
    tried and dropped: at this size a bar beside the text reads as a letter.
    """
    width = len(word) * 5 + (len(word) - 1) * 2
    height = 14
    x = (N - width) // 2
    y = (N - height) // 2

    def frame(shown):
        c = Canvas()
        part = word[:shown]
        if part:
            c.text(x + 1, y + 1, part, "d", sx=1, sy=2, gap=2)
            c.text(x, y, part, colour, sx=1, sy=2, gap=2)
        return c

    whole = frame(len(word))
    return [whole, whole, whole] + [frame(n) for n in range(1, len(word))]


# ---- the pack ------------------------------------------------------------

HEART = """
........................
........................
........................
....rrrrr......rrrrr....
...rrrrrrr....rrrrrrr...
..rrrwwrrrr..rrrrrrrrr..
..rrwwrrrrrrrrrrrrrrrr..
.rrrwwrrrrrrrrrrrrrrrrr.
.rrrwrrrrrrrrrrrrrrrrrr.
.rrrrrrrrrrrrrrrrrrrrrr.
.rrrrrrrrrrrrrrrrrrrrrr.
..rrrrrrrrrrrrrrrrrrrr..
..rrrrrrrrrrrrrrrrrrrr..
...rrrrrrrrrrrrrrrrrr...
....rrrrrrrrrrrrrrrr....
.....rrrrrrrrrrrrrr.....
......rrrrrrrrrrrr......
.......rrrrrrrrrr.......
........rrrrrrrr........
.........rrrrrr.........
..........rrrr..........
...........rr...........
........................
........................
"""


def heart():
    big = Canvas(HEART)
    return [big, big.eroded()]


def heartbreak():
    whole = Canvas(HEART)
    crack = [12, 12, 12, 12, 11, 10, 11, 12, 13, 14, 13, 12, 11, 12, 13, 12, 11, 12, 12, 12, 12, 12, 12, 12]
    out = Canvas()
    for y in range(N):
        for x in range(N):
            ch = whole.g[y][x]
            if ch == "." or x == crack[y]:
                continue
            out.px(x - 1 if x < crack[y] else x + 1, y + (0 if x < crack[y] else 1), ch)
    return [out]


THUMB = """
........................
........................
...........aa...........
..........aaaa..........
..........aaaa..........
.........aaaaa..........
.........aaaa...........
........aaaaa...........
.......aaaaaaaaaaaaa....
.bbb..aaaaaaaaaaaaaaa...
.bbb.aaaaaaaaaaaaaaaa...
.bbb.aaaaaaaaaannnnn....
.bbb.aaaaaaaaaaaaaaaa...
.bbb.aaaaaaaaaaaaaaaa...
.bbb.aaaaaaaaaannnnn....
.bbb.aaaaaaaaaaaaaaa....
.bbb.aaaaaaaaaaaaaaa....
.bbb.aaaaaaaaaannnn.....
.bbb.aaaaaaaaaaaaaa.....
.bbb..aaaaaaaaaaaa......
........................
........................
........................
........................
"""


def thumbsup():
    still = Canvas(THUMB).shifted(0, 1)
    return [still, still.shifted(0, -1)]


def thumbsdown():
    still = Canvas(THUMB).rotated180().shifted(0, -1)
    return [still, still.shifted(0, 1)]


FIRE = """
........................
...........r............
..........rr............
..........rrr...........
.........rrrr.....r.....
.........rrrrr....rr....
....r...rrrrrr...rrr....
....rr..rrrrrrr..rrr....
....rrr.rrrrrrrrrrrr....
....rrrrrrryrrrrrrrr....
...rrrrrrryyrrrrrrrrr...
...rrrrrrryyyrrrryrrr...
...rrrrrryyyyyrryyrrr...
...rrrrryyyyyyyyyyrrr...
...rrrryyyyyyyyyyyrrr...
...rrrryyyywyyyyyyrrr...
...rrrryyywwwyyyyyrrr...
....rrrryywwwwyyyrrr....
....rrrryywwwwyyyrrr....
.....rrrryywwyyyrrr.....
......rrrryyyyyrrr......
........rrrrrrrr........
........................
........................
"""


def fire():
    f = Canvas(FIRE)
    return [f, f.mirrored()]


def eyes():
    frames = []
    for look in (-1, 1):
        c = Canvas()
        for cx in (7, 17):
            c.ellipse(cx, 12, 4.6, 7.5, "w")
        c = c.outlined()
        for cx in (7, 17):
            px = cx - 2 + look
            c.rect(px, 11, 4, 6, "n")
            # The glint is what makes a dark shape read as a pupil rather
            # than a hole punched through the eye.
            c.px(px + 1, 12, "w")
        frames.append(c)
    return frames


def lol():
    def skull(jaw_open):
        c = Canvas()
        c.ellipse(12, 9.5, 9.5, 8, "w")
        c.rect(6, 13, 12, 6, "w")
        if jaw_open:
            c.rect(7, 19, 10, 2, "w")
        c = c.outlined()
        # Eyes squeezed shut with laughing: two upturned arcs.
        for ex in (8, 15):
            c.rect(ex - 2, 9, 2, 1, "n")
            c.rect(ex, 8, 1, 1, "n")
            c.rect(ex + 1, 9, 2, 1, "n")
            c.rect(ex - 3, 10, 1, 1, "n")
            c.rect(ex + 3, 10, 1, 1, "n")
        c.rect(11, 12, 2, 2, "n")
        if jaw_open:
            c.rect(8, 15, 8, 4, "n")
            for tx in (9, 11, 13):
                c.rect(tx, 15, 1, 1, "w")
        else:
            c.rect(8, 16, 8, 1, "n")
            for tx in (9, 11, 13, 15):
                c.rect(tx, 16, 1, 1, "w")
        # Tears of laughter, flicked out from the corners of the eyes.
        for x, y in ((3, 8), (2, 9), (1, 10), (1, 11)):
            c.px(x, y, "b")
            c.px(N - 1 - x, y, "b")
        return c

    return [skull(True), skull(False).shifted(0, 1)]


def hi():
    def ghost(arm_up, hem_shift):
        c = Canvas()
        c.ellipse(11, 9, 7, 7, "w")
        c.rect(4, 9, 14, 10, "w")
        for i, x in enumerate(range(4, 18, 3)):
            if (i + hem_shift) % 2 == 0:
                c.rect(x, 19, 3, 2, "w")
            else:
                c.rect(x, 19, 3, 1, "w")
        if arm_up:
            c.rect(18, 9, 2, 2, "w")
            c.rect(19, 5, 3, 4, "w")
        else:
            c.rect(18, 10, 3, 2, "w")
            c.rect(20, 8, 3, 3, "w")
        c = c.outlined()
        c.rect(8, 7, 2, 3, "n")
        c.rect(13, 7, 2, 3, "n")
        c.ellipse(11.5, 13, 1.6, 1.3, "n")
        return c

    return [ghost(True, 0), ghost(False, 1)]


def cry():
    def face(drop):
        c = Canvas()
        c.ellipse(12, 12, 10, 10, "y")
        # Brows tilted up in the middle, shut eyes, a turned-down mouth.
        c.rect(5, 6, 2, 1, "n")
        c.rect(7, 5, 2, 1, "n")
        c.rect(15, 5, 2, 1, "n")
        c.rect(17, 6, 2, 1, "n")
        c.rect(6, 9, 4, 1, "n")
        c.rect(14, 9, 4, 1, "n")
        c.rect(9, 16, 6, 1, "n")
        c.rect(8, 17, 1, 2, "n")
        c.rect(15, 17, 1, 2, "n")
        # Two streams, and a drop that falls between frames. Ink, not
        # accentAlt: several skins make accentAlt and warn the same colour,
        # and the tears vanished into the face.
        c.rect(7, 10, 2, 5 + drop, "w")
        c.rect(15, 10, 2, 5 + drop, "w")
        c.rect(7, 17 + drop * 2, 2, 2, "w")
        c.rect(15, 17 + drop * 2, 2, 2, "w")
        return c

    return [face(0), face(1)]


def zzz():
    def frame(rise):
        c = Canvas()
        c.ellipse(9, 14, 7.5, 7.5, "b")
        c.ellipse(12.5, 11.5, 6.5, 6.5, ".")
        c.text(13, 9 - rise, "Z", "i")
        for y, row in enumerate(SMALL_Z):
            for x, bit in enumerate(row):
                if bit == "#":
                    c.px(19 + x, 3 - rise + y, "i")
        return c

    return [frame(0), frame(1)]


def coffee():
    def frame(phase):
        c = Canvas()
        c.rect(4, 11, 13, 10, "w")
        c = c.outlined()
        c.rect(5, 11, 11, 2, "b")
        c.rect(17, 13, 3, 1, "i")
        c.rect(19, 13, 1, 5, "i")
        c.rect(17, 17, 3, 1, "i")
        c.rect(3, 21, 15, 1, "d")
        for sx in (7, 12):
            for y in range(2, 9):
                wiggle = 1 if (y + phase + sx) % 4 < 2 else 0
                c.px(sx + wiggle, y, "d")
        return c

    return [frame(0), frame(2)]


def party():
    def frame(spread):
        c = Canvas()
        # The popper: apex at bottom left, mouth facing up and to the right.
        c.polygon([(1.5, 22.5), (5, 11), (13, 19)], "y")
        for t in (0.35, 0.62):
            ax, ay = 1.5 + (5 - 1.5) * t, 22.5 + (11 - 22.5) * t
            bx, by = 1.5 + (13 - 1.5) * t, 22.5 + (19 - 22.5) * t
            for i in range(9):
                f = i / 8
                c.px(int(ax + (bx - ax) * f), int(ay + (by - ay) * f), "r")
        # Confetti thrown out in a fan from the mouth, further each frame.
        mx, my = 9, 15
        bits = [
            (-60, 5, "a"), (-45, 7, "r"), (-30, 6, "i"), (-15, 8, "b"),
            (-75, 8, "g"), (-50, 10, "i"), (-20, 11, "a"), (-35, 12, "r"),
            (-65, 12, "b"), (-5, 9, "g"), (-80, 4, "r"), (-10, 13, "i"),
        ]
        for i, (angle, dist, colour) in enumerate(bits):
            d = dist + spread
            x = mx + d * math.cos(math.radians(angle))
            y = my + d * math.sin(math.radians(angle))
            if i % 3 == 0:
                c.rect(int(x), int(y), 2, 1, colour)
            elif i % 3 == 1:
                c.rect(int(x), int(y), 1, 2, colour)
            else:
                c.px(int(x), int(y), colour)
        return c

    return [frame(0), frame(2)]


def what():
    def frame(lift):
        c = Canvas()
        c.rect(2, 3 - lift, 20, 20, "y")
        c.rect(2, 3 - lift, 20, 1, "b")
        c.rect(2, 22 - lift, 20, 1, "b")
        c.rect(2, 3 - lift, 1, 20, "b")
        c.rect(21, 3 - lift, 1, 20, "b")
        for x, y in ((4, 5), (19, 5), (4, 20), (19, 20)):
            c.px(x, y - lift, "n")
        c.paste("""
        .nnnnnn.
        nn....nn
        nn....nn
        .....nn.
        ....nn..
        ...nn...
        ...nn...
        ........
        ...nn...
        ...nn...
        """, 8, 7 - lift)
        return c

    return [frame(0), frame(1)]


def bug():
    def frame(step):
        c = Canvas()
        c.ellipse(12, 14, 6, 7, "g")
        c.ellipse(12, 6.5, 3.5, 3, "g")
        c.rect(12, 8, 1, 13, "n")
        c.rect(9, 12, 2, 2, "n")
        c.rect(14, 15, 2, 2, "n")
        c.rect(9, 3, 1, 2, "g")
        c.rect(8, 2, 1, 1, "g")
        c.rect(15, 3, 1, 2, "g")
        c.rect(16, 2, 1, 1, "g")
        for i, y in enumerate((11, 15, 19)):
            lift = (step + i) % 2
            c.rect(3, y - lift, 3, 1, "g")
            c.rect(18, y - (1 - lift), 3, 1, "g")
        return c

    return [frame(0), frame(1)]


# name: (label shown in the picker and as the fallback text, frames)
PACK = [
    ("heart", "love", heart),
    ("heartbreak", "heartbreak", heartbreak),
    ("thumbsup", "yes", thumbsup),
    ("thumbsdown", "no", thumbsdown),
    ("lol", "lol", lol),
    ("cry", "sad", cry),
    ("fire", "fire", fire),
    ("eyes", "looking", eyes),
    ("hi", "hi", hi),
    ("zzz", "sleepy", zzz),
    ("coffee", "coffee", coffee),
    ("party", "party", party),
    ("what", "what?", what),
    ("bug", "bug", bug),
    ("gg", "gg", lambda: text_sticker("GG", "a")),
    ("ack", "ack", lambda: text_sticker("ACK", "g")),
    ("brb", "brb", lambda: text_sticker("BRB", "b")),
    ("404", "404", lambda: text_sticker("404", "r")),
]


def build():
    pack = []
    for name, label, draw in PACK:
        frames = [f.rows() for f in draw()]
        for frame in frames:
            assert len(frame) == N, (name, len(frame))
            for row in frame:
                assert len(row) == N, (name, row)
                assert set(row) <= ROLES, (name, set(row) - ROLES)
            assert any(ch != "." for row in frame for ch in row), f"{name} is empty"
        pack.append((name, label, frames))
    names = [n for n, _, _ in pack]
    assert len(names) == len(set(names)), "duplicate sticker names"
    return pack


def write_dart(pack):
    out = [
        "//    ByteChat",
        "//    Copyright (C) 2026 Saurabh Kumar Yadav",
        "//",
        "//    This program is free software: you can redistribute it and/or modify",
        "//    it under the terms of the GNU General Public License as published by",
        "//    the Free Software Foundation, either version 3 of the License, or",
        "//    (at your option) any later version.",
        "//",
        "//    This program is distributed in the hope that it will be useful,",
        "//    but WITHOUT ANY WARRANTY; without even the implied warranty of",
        "//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the",
        "//    GNU General Public License for more details.",
        "//",
        "//    You should have received a copy of the GNU General Public License",
        "//    along with this program.  If not, see <https://www.gnu.org/licenses/>.",
        "",
        "// Generated by tool/gen_stickers.py. Edit the art there, not here.",
        "",
        "// dart format off",
        "",
        "/// name -> (label, frames). Each frame is 24 rows of 24 role characters.",
        "const Map<String, (String, List<List<String>>)> stickerArt = {",
    ]
    for name, label, frames in pack:
        out.append(f"  '{name}': ('{label}', [")
        for frame in frames:
            out.append("    [")
            for row in frame:
                out.append(f"      '{row}',")
            out.append("    ],")
        out.append("  ]),")
    out.append("};")
    out.append("")
    with open(OUT, "w") as handle:
        handle.write("\n".join(out))


PALETTES = {
    "phosphor": {
        "bg": (0x0D, 0x10, 0x0D), "a": (0x74, 0xC2, 0x5C), "b": (0xC0, 0x95, 0x53),
        "i": (0xBF, 0xD6, 0xB8), "d": (0x6B, 0x7F, 0x66), "r": (0xCC, 0x5F, 0x52),
        "y": (0xC0, 0x95, 0x53), "g": (0x74, 0xC2, 0x5C),
        "w": (0xBF, 0xD6, 0xB8), "n": (0x0D, 0x10, 0x0D),
    },
    "paper": {
        "bg": (0xE6, 0xE1, 0xD6), "a": (0x3F, 0x6B, 0x54), "b": (0x8C, 0x5A, 0x3C),
        "i": (0x26, 0x24, 0x20), "d": (0x6E, 0x68, 0x5C), "r": (0xA3, 0x3B, 0x2E),
        "y": (0x8A, 0x6D, 0x2B), "g": (0x3F, 0x6B, 0x54),
        "w": (0xE6, 0xE1, 0xD6), "n": (0x26, 0x24, 0x20),
    },
}


def write_sheet(pack, path, palette, scale=5, pad=8):
    """Every sticker, every frame, on the chat background."""
    cols = max(len(frames) for _, _, frames in pack)
    width = cols * (N * scale + pad) + pad
    height = len(pack) * (N * scale + pad) + pad
    bg = palette["bg"]
    pixels = [[bg] * width for _ in range(height)]
    for row, (_, _, frames) in enumerate(pack):
        for col, frame in enumerate(frames):
            ox = pad + col * (N * scale + pad)
            oy = pad + row * (N * scale + pad)
            for y in range(N):
                for x in range(N):
                    ch = frame[y][x]
                    if ch == ".":
                        continue
                    colour = palette[ch]
                    for yy in range(scale):
                        for xx in range(scale):
                            pixels[oy + y * scale + yy][ox + x * scale + xx] = colour
    raw = bytearray()
    for line in pixels:
        raw.append(0)
        for r, g, b in line:
            raw += bytes((r, g, b))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    with open(path, "wb") as handle:
        handle.write(
            b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + chunk(b"IEND", b"")
        )


def main():
    pack = build()
    write_dart(pack)
    print(f"wrote {OUT}: {len(pack)} stickers")
    if "--preview" in sys.argv:
        directory = sys.argv[sys.argv.index("--preview") + 1]
        for name, palette in PALETTES.items():
            path = os.path.join(directory, f"stickers_{name}.png")
            write_sheet(pack, path, palette)
            print(f"wrote {path}")


if __name__ == "__main__":
    main()
