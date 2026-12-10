"""Bit-accurate model of the 2D overlay, drawn after walls and sprites.

Three primitives:
    rect(x, y, w, h, color)                 solid fill
    text(x, y, scale, color, string)        8x8 font (rtl/display/font_rom.vhd), scale 1 or 2,
                                            only lit font pixels are written
    blit(x, y, frame)                       an art frame scaled x2, texel 255 transparent,
                                            clipped to the screen
Fixed layouts driven by the HUD values (game.Game.hud()); numbers are right-aligned in fixed
widths so nothing moves.

Screens by game flow:
    TITLE, SCORE (the ending), DEAD   full-screen pages (no 3D view)
    PLAYING, PAUSED                   3D view + weapon + crosshair + status bar + PAUSED box
                                      + debug
Pickups show only as the screen's gold flash (game.tint()), not as text.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "font"))
from make_font import glyph_rows  # noqa: E402

import art  # noqa: E402

W, H = 320, 240
BAR_Y = 208
C_BLACK, C_LGRAY, C_LCYAN, C_YELLOW, C_WHITE = 0, 7, 11, 14, 15
C_BAR = 16 * 14 + 3          # steel ramp, dark
C_TITLE_BG = 16 * 4 + 2
C_SCORE_BG = 16 * 7 + 2
C_DEAD_BG = 16 * 4 + 9        # blood red (red ramp, shade 9)

def num(v, width):
    return ("%*d" % (width, v))[-width:]


class Canvas:
    def __init__(self, image):
        self.img = image

    def put(self, x, y, c):
        if 0 <= x < W and 0 <= y < H:
            self.img[y * W + x] = c

    def rect(self, x, y, w, h, c):
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.put(xx, yy, c)

    def text(self, x, y, scale, c, s):
        for k, ch in enumerate(s):
            rows = glyph_rows(ord(ch) & 127)
            for r in range(8):
                bits = rows[r]
                for b in range(8):
                    if bits & (0x80 >> b):
                        for dy in range(scale):
                            for dx in range(scale):
                                self.put(x + (8 * k + b) * scale + dx, y + r * scale + dy, c)

    def text_center(self, y, scale, c, s):
        self.text((W - len(s) * 8 * scale) // 2, y, scale, c, s)

    def blit(self, x, y, frame, blob, table):
        off, fw, fh = table[frame]
        for u in range(fw):
            for v in range(fh):
                t = blob[off + u * fh + v]
                if t != art.T:
                    for d in range(4):
                        self.put(x + 2 * u + (d & 1), y + 2 * v + (d >> 1), t)


def draw_overlay(image, hud, blob, table, debug_values=(0, 0, 0, 0)):
    """Draws the overlay for the game's flow state into image (3D view already drawn)."""
    cv = Canvas(image)
    flow = hud["flow"]
    if flow == 0:   # TITLE
        cv.rect(0, 0, W, H, C_TITLE_BG)
        cv.text_center(60, 2, C_YELLOW, "FIRST-PERSON")     # the title, two lines at
        cv.text_center(80, 2, C_YELLOW, "GATE ARRAY")       # scale 2 (one would be 368 px)
        cv.text_center(184, 1, C_WHITE, "PRESS SPACE OR FIRE")
        return
    if flow == 5:   # SCORE: the end of the game
        cv.rect(0, 0, W, H, C_SCORE_BG)
        cv.text_center(30, 2, C_YELLOW, "CONGRATULATIONS")
        cv.text_center(56, 1, C_WHITE, "YOU REACHED THE END")
        cv.text_center(196, 1, C_LGRAY, "PRESS SPACE OR FIRE")
        return
    if flow == 4:   # DEAD: plain red
        cv.rect(0, 0, W, H, C_DEAD_BG)
        cv.text_center(116, 1, C_WHITE, "YOU DIED - PRESS SPACE OR FIRE")
        return
    # PLAYING, PAUSED: HUD over the 3D view
    cv.blit(96, 88 + hud["bob"], hud["wframe"], blob, table)
    # Crosshair: a plus 2 pixels thick around a 2 x 2 gap at columns 159..160 and rows
    # 119..120, arms 3 long. The weapons are drawn x2, so their center line falls between
    # columns 159 and 160; an even-width crosshair shares it (a 1-pixel one cannot), and the
    # hitscan column 160 is inside it
    for x, y, w, h in ((159, 116, 2, 3), (159, 121, 2, 3), (156, 119, 3, 2), (161, 119, 3, 2)):
        cv.rect(x, y, w, h, C_WHITE)
    # Status bar: four groups with equal gaps (23 or 24 pixels) between them and at the
    # edges; each label and each value at its widest (100%, 200, 3) centered in its group,
    # counting only lit columns (a glyph is 5 of its 8 columns); fewer digits keep their
    # places, the leading ones blank
    cv.rect(0, BAR_Y, W, H - BAR_Y, C_BAR)
    for x, label in ((29, "HEALTH"), (115, "ARMOR"), (193, "AMMO"), (252, "WEAPON")):
        cv.text(x, 211, 1, C_LGRAY, label)
    cv.text(23, 221, 2, C_YELLOW, num(hud["health"], 3) + "%")
    cv.text(105, 221, 2, C_YELLOW, num(hud["armor"], 3) + "%")
    cv.text(187, 221, 2, C_YELLOW, num(hud["ammo"], 3))
    cv.text(269, 221, 2, C_YELLOW, str(hud["weapon"]))
    if flow == 3:
        # The box 3 pixels left of center, like the word (its last glyph's blank columns)
        cv.rect(97, 96, 120, 24, C_BLACK)
        cv.text_center(100, 2, C_WHITE, "PAUSED")
    if hud["debug"]:
        labels = ["RENDER ", "SRAM   ", "LATE   ", "SPRITES"]
        for k, (lab, val) in enumerate(zip(labels, debug_values)):
            cv.text(4, 16 + 10 * k, 1, C_LCYAN, lab + " " + num(val, 7))
