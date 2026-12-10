"""Procedural textures (original art): 64 x 64 palette indices, plain colors with simple
structure (seams, mortar, rivets, lamps) and no per-texel noise; the only hash (slime drip
lengths) gives the same output on every machine and Python version.

Wall textures (tile wall_tex 1..9):
    1 brick    2 stone blocks    3 wood planks    4 metal panels
    5 tech panel with lights     6 green slime stone    7 blue tiles    8 door
    9 exit switch (ROM slot 8)
Flats (floor_tex / ceil_tex 0..3):
    0 floor checker    1 dirt    2 ceiling panels with lamps    3 wood ceiling

Storage (what the RTL ROMs expect):
    walls column-major: texel (u, v) at u * 64 + v  (the rasterizer walks down a column)
    flats row-major:    texel (u, v) at v * 64 + u
"""

from palette import ramp_index

SIZE = 64
GRAY, BROWN, TAN, RED, ORANGE, YELLOW, GREEN, OLIVE, TEAL, BLUE, PURPLE, FLESH, BRICK, \
    STEEL, STONE = range(1, 16)


def hash2(x, y, seed):
    """Deterministic 0..65535 noise from integer coordinates."""
    h = (x * 374761393 + y * 668265263 + seed * 2246822519) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return (h ^ (h >> 16)) & 0xFFFF


def shade(ramp, s):
    return ramp_index(ramp, max(0, min(15, int(s))))


def brick():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        row = v // 16
        for u in range(SIZE):
            uu = (u + (16 if row % 2 else 0)) % SIZE
            mortar = (v % 16 in (0, 15)) or (uu % 32 in (0, 31))
            t[v][u] = shade(STONE, 6) if mortar else shade(BRICK, 9)
    return t


def stone():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            edge = (u % 32 in (0, 31)) or (v % 21 == 0)
            t[v][u] = shade(GRAY, 4 if edge else 9)
    return t


def wood():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            plank = u // 16
            seam = u % 16 == 0
            t[v][u] = shade(BROWN, 3 if seam else (8 if plank % 2 else 9))
    return t


def metal():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            seam = (u % 32 in (0, 31)) or (v % 32 in (0, 31))
            rivet = (u % 32 in (3, 28)) and (v % 32 in (3, 28))
            b = 9
            if seam:
                b = 4
            if rivet:
                b = 14
            t[v][u] = shade(STEEL, b)
    return t


def tech():
    t = metal()
    for v in range(SIZE):
        for u in range(SIZE):
            if 12 <= u < 52 and 20 <= v < 44:
                t[v][u] = shade(STEEL, 3)
                # Three rows of lights, 2 texels tall (thin lines vanish at a distance),
                # 4 wide with 4-texel gaps, centered in the panel: u 18..45, v 25..38
                if v in (25, 26, 31, 32, 37, 38) and 18 <= u < 46 and ((u - 18) // 4) % 2 == 0:
                    t[v][u] = shade(GREEN, 13)
    return t


def slime():
    """Stone with green slime dripping down (one drip length per 4 texel columns)."""
    t = stone()
    for v in range(SIZE):
        for u in range(SIZE):
            if v < 12 + (hash2(u // 4, 0, 14) % 30):
                t[v][u] = shade(GREEN, 7)
    return t


def blue_tiles():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            grout = (u % 16 == 0) or (v % 16 == 0)
            t[v][u] = shade(GRAY, 6) if grout else shade(BLUE, 9)
    return t


def door():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            frame = u < 4 or u >= 60 or v < 4 or v >= 60
            b = 10
            ramp = STEEL
            if frame:
                b = 5
            elif 8 <= u < 56 and v % 12 == 6:
                b = 6  # horizontal ribs
            if 50 <= u < 54 and 28 <= v < 36:
                ramp, b = YELLOW, 12  # handle
            t[v][u] = shade(ramp, b)
    return t


def exit_switch():
    """The exit switch (wall texture 9, only on exit switch tiles): a yellow and black hazard
    frame around a dark panel with a big red push button in a steel ring. Stored mirrored:
    every wall face shows its texture with u running from right to left (render.hit_tex_col),
    so the button's highlight lands at its top left on screen."""
    t = [[shade(STEEL, 4)] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            if u < 5 or u >= 59 or v < 5 or v >= 59:
                # Diagonal stripes, 4 texels wide
                t[v][u] = shade(YELLOW, 13) if ((u + v) // 4) % 2 == 0 else shade(GRAY, 1)
            # Button in the middle of the panel, (31.5, 31.5)
            d = (u - 31.5) ** 2 + (v - 31.5) ** 2
            if d <= 11.5 ** 2:
                t[v][u] = shade(STEEL, 6 if d > 10 ** 2 else 10)
            if d <= 8.5 ** 2:
                t[v][u] = shade(RED, 9 if d > 7.5 ** 2 else 13)
            if (u - 28.5) ** 2 + (v - 28.5) ** 2 <= 2.0 ** 2:
                t[v][u] = shade(RED, 15)                        # its highlight, top left
    return [row[::-1] for row in t]


def floor_tiles():
    """Two plain colors in a checker of half-tile squares."""
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            checker = ((u // 32) + (v // 32)) % 2
            t[v][u] = shade(TAN, 8) if checker else shade(STONE, 6)
    return t


def dirt():
    return [[shade(BROWN, 6)] * SIZE for _ in range(SIZE)]


def ceiling_panels():
    t = [[0] * SIZE for _ in range(SIZE)]
    for v in range(SIZE):
        for u in range(SIZE):
            seam = (u % 32 == 0) or (v % 32 == 0)
            lamp = 12 <= u % 32 < 20 and 12 <= v % 32 < 20
            if lamp:
                t[v][u] = shade(YELLOW, 15)
            else:
                t[v][u] = shade(GRAY, 4 if seam else 8)
    return t


def wood_ceiling():
    t = wood()
    # Rotate so the boards run the other way from the walls
    return [[t[u][v] for u in range(SIZE)] for v in range(SIZE)]


WALLS = [brick, stone, wood, metal, tech, slime, blue_tiles, door]
FLATS = [floor_tiles, dirt, ceiling_panels, wood_ceiling]


def wall_textures():
    """List of the 9 wall textures (ROM slots 0..8), each a flat list in column-major order
    (u * 64 + v)."""
    out = []
    for f in WALLS + [exit_switch]:
        t = f()
        out.append([t[v][u] for u in range(SIZE) for v in range(SIZE)])
    return out


def flat_textures():
    """List of 4 flats, each a flat list in row-major order (v * 64 + u)."""
    out = []
    for f in FLATS:
        t = f()
        out.append([t[v][u] for v in range(SIZE) for u in range(SIZE)])
    return out
