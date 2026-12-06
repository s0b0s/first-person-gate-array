"""Procedural sprite art (original): monsters, items, fireballs and first-person weapons.

Index 255 is transparent. 57 frames, 196,608 bytes:

    0..37   monsters, 64 x 64: Grunt 0..8, Fiend 9..17, Brute 18..26, Boss 27..37
            per type: 0 stand, 1 walk A, 2 walk B, 3 attack, 4 pain, 5..7 dying, 8 corpse
            (the Boss adds 9, a copy of walk A that no state uses, and 10 second attack)
    38..49  items and effects, 32 x 32 (see ITEM_FRAMES; an item of kind k is frame 38 + k)
    50..56  first-person weapons, 64 x 64 (see WEAPON_FRAMES)

In SRAM (copied from flash at boot to ART_BASE = 0x40000) frames are packed column-major
(texel (u, v) at offset + u * height + v), so a sprite column is consecutive bytes.
FRAME_TABLE gives (offset from ART_BASE, width, height) per frame.

A texel is one world unit (1/64 tile), like wall texels, so a 64 x 64 monster stands one
tile tall and the wall texture step works for sprites too.
"""

from palette import ramp_index, TRANSPARENT

T = TRANSPARENT
GRAY, BROWN, TAN, RED, ORANGE, YELLOW, GREEN, OLIVE, TEAL, BLUE, PURPLE, FLESH, BRICK, \
    STEEL, STONE = range(1, 16)

ITEM_FRAMES = ["medikit", "armor", "bullets", "shells", "shotgun", "key1", "key2",
               "rifle", "fireball_a", "fireball_b", "explosion_a", "explosion_b"]
WEAPON_FRAMES = ["pistol", "pistol_fire", "shotgun", "shotgun_fire", "shotgun_pump", "rifle",
                 "rifle_fire"]

MONSTER_BASE = {"grunt": 0, "fiend": 9, "brute": 18, "boss": 27}
ITEM_BASE = 38
WEAPON_BASE = 50
ART_BASE = 0x40000


class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.p = [[T] * w for _ in range(h)]

    def put(self, x, y, c):
        x, y = int(x), int(y)
        if 0 <= x < self.w and 0 <= y < self.h:
            self.p[y][x] = c

    def ellipse(self, cx, cy, rx, ry, ramp, light=11, dark=4):
        """Filled ellipse shaded from light (top left) to dark (bottom right)."""
        for y in range(int(cy - ry), int(cy + ry) + 1):
            for x in range(int(cx - rx), int(cx + rx) + 1):
                dx, dy = (x - cx) / max(rx, 0.5), (y - cy) / max(ry, 0.5)
                d = dx * dx + dy * dy
                if d <= 1.0:
                    s = light - (dark if d > 0.75 else 0) - int(2 * (dx + dy))
                    self.put(x, y, ramp_index(ramp, max(1, min(15, s))))

    def rect(self, x0, y0, x1, y1, ramp, shade):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                edge = x in (x0, x1) or y in (y0, y1)
                self.put(x, y, ramp_index(ramp, max(1, shade - (3 if edge else 0))))

    def shape(self, inside, ramp, shade, rim=3):
        """Fills every texel where inside(x, y) holds; texels on the outline (any of the 8
        neighbors outside the shape, so inner corners close the border too) are rim shades
        darker, and overlapping parts of one shape share a single border."""
        for y in range(self.h):
            for x in range(self.w):
                if inside(x, y):
                    edge = not all(inside(x + dx, y + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1))
                    self.put(x, y, ramp_index(ramp, max(1, shade - (rim if edge else 0))))

    def limb(self, x0, y0, x1, y1, width, ramp, shade):
        steps = int(max(abs(x1 - x0), abs(y1 - y0), 1))
        for i in range(steps + 1):
            x = x0 + (x1 - x0) * i / steps
            y = y0 + (y1 - y0) * i / steps
            self.ellipse(x, y, width / 2, width / 2, ramp, shade, 2)

    def column_major(self):
        return [self.p[v][u] for u in range(self.w) for v in range(self.h)]


def humanoid(c, body, skin, pose, size=1.0, horns=False, head_ramp=None, bulk=1.0):
    """A standing figure in a 64 x 64 frame, feet on the bottom row.

    pose: stand, walk_a, walk_b, attack, attack2, pain, die1, die2, die3, corpse.
    """
    s = size
    cx = 32
    if pose in ("die1", "die2", "die3", "corpse"):
        # Falling over: lower and wider each step, corpse flat on the ground
        k = {"die1": 0.75, "die2": 0.5, "die3": 0.3, "corpse": 0.18}[pose]
        h = 56 * s * k
        c.ellipse(cx, 63 - h / 2, 14 * s * bulk + (1 - k) * 12, h / 2 + 2, body, 8)
        c.ellipse(cx + (1 - k) * 16, 63 - h * 0.8, 6 * s, 6 * s * max(k, 0.4), head_ramp or skin, 9)
        if pose in ("die3", "corpse"):
            for i in range(6):
                c.put(cx - 10 + 4 * i, 62, ramp_index(RED, 6))
                c.put(cx - 9 + 4 * i, 63, ramp_index(RED, 4))
        return
    lean = {"pain": -3, "attack": 2, "attack2": 2}.get(pose, 0)
    legs = {"walk_a": 6, "walk_b": -6}.get(pose, 0)
    top = 63 - int(56 * s)
    # Legs
    c.limb(cx - 6 * bulk, 63 - 22 * s, cx - 6 * bulk - legs, 62, 7 * s * bulk, body, 6)
    c.limb(cx + 6 * bulk, 63 - 22 * s, cx + 6 * bulk + legs, 62, 7 * s * bulk, body, 7)
    # Torso
    c.ellipse(cx + lean, top + 30 * s, 12 * s * bulk, 16 * s, body, 10)
    # Arms
    if pose in ("attack", "attack2"):
        c.limb(cx + 10 * bulk, top + 22 * s, cx + 24, top + 26 * s, 6 * s, skin, 9)
        c.limb(cx - 10 * bulk, top + 22 * s, cx + 18, top + 30 * s, 6 * s, skin, 8)
        flash = YELLOW if pose == "attack" else ORANGE
        c.ellipse(cx + 27, top + 26 * s, 4, 4, flash, 15, 1)
    else:
        swing = 4 if pose == "walk_a" else (-4 if pose == "walk_b" else 0)
        up = -10 if pose == "pain" else 0
        c.limb(cx - 12 * bulk, top + 22 * s, cx - 15 * bulk + swing, top + 42 * s + up, 6 * s, skin, 8)
        c.limb(cx + 12 * bulk, top + 22 * s, cx + 15 * bulk - swing, top + 42 * s + up, 6 * s, skin, 9)
    # Head
    c.ellipse(cx + lean, top + 9 * s, 8 * s, 8 * s, head_ramp or skin, 11)
    for ex in (-3, 3):
        c.put(int(cx + lean + ex), int(top + 8 * s), ramp_index(RED if pose != "pain" else YELLOW, 15))
    if horns:
        c.limb(cx + lean - 6, top + 4, cx + lean - 10, top - 2, 3, TAN, 12)
        c.limb(cx + lean + 6, top + 4, cx + lean + 10, top - 2, 3, TAN, 12)


POSES = ["stand", "walk_a", "walk_b", "attack", "pain", "die1", "die2", "die3", "corpse"]


def monster_frames():
    frames = []
    for pose in POSES:  # Grunt: soldier in olive with a skin-colored head
        c = Canvas(64, 64)
        humanoid(c, OLIVE, FLESH, pose, size=0.9)
        frames.append(c)
    for pose in POSES:  # Fiend: brown imp with horns
        c = Canvas(64, 64)
        humanoid(c, BROWN, BRICK, pose, size=0.85, horns=True)
        frames.append(c)
    for pose in POSES:  # Brute: bulky pink demon
        c = Canvas(64, 64)
        humanoid(c, FLESH, FLESH, pose, size=0.8, bulk=1.5, head_ramp=RED)
        frames.append(c)
    for pose in POSES + ["walk_a", "attack2"]:  # Boss: big steel and purple
        c = Canvas(64, 64)
        humanoid(c, STEEL, PURPLE, pose, size=1.0, horns=True, bulk=1.3, head_ramp=PURPLE)
        frames.append(c)
    assert len(frames) == 38
    return frames


def item_frame(name):
    c = Canvas(32, 32)
    if name == "medikit":
        # A gray box with a red cross that has one border around its outline (the bars do
        # not outline each other), symmetric about the frame center (15.5)
        c.rect(4, 14, 27, 31, GRAY, 14)
        vx0, vx1, vy0, vy1, hx0, hx1, hy0, hy1 = 13, 18, 16, 29, 6, 25, 20, 25
        c.shape(lambda x, y: (vx0 <= x <= vx1 and vy0 <= y <= vy1) or
                (hx0 <= x <= hx1 and hy0 <= y <= hy1), RED, 13)
    elif name == "armor":
        # Blue body armor (a breastplate) seen from the front: rounded shoulder pads, a
        # scooped neck, a raised chest plate with a center ridge, belly bands, a narrower
        # waist and a belt.
        # Symmetric: m is the distance from the nearer side edge
        def inside(x, y):
            m = min(x, 31 - x)
            if y < 9 or y > 31:
                return False
            if y <= 13 and m >= 10 + (y - 9):
                return False                                    # neck
            pad = ((m - 6.5) / 5.0) ** 2 + ((y - 12.5) / 4.0) ** 2 <= 1.0
            if y <= 23:
                return pad or m >= 7                            # pads and chest, 7..24
            return m >= 9                                       # waist, 9..22
        c.shape(inside, BLUE, 10, 5)
        for y in range(10, 18):                                 # pad edge over the chest
            for x in (8, 23):
                if inside(x, y):
                    c.put(x, y, ramp_index(BLUE, 5))
        c.shape(lambda x, y: 10 <= x <= 21 and 14 <= y <= 19 and
                not ((x in (10, 21)) and (y in (14, 19))), BLUE, 13, 2)   # chest plate
        c.rect(15, 14, 16, 19, BLUE, 15)                        # its ridge
        c.rect(9, 21, 22, 21, BLUE, 8)                          # belly bands
        c.rect(9, 25, 22, 25, BLUE, 8)
        c.rect(9, 29, 22, 31, BLUE, 9)                          # belt
        c.rect(14, 29, 17, 31, YELLOW, 12)                      # buckle
    elif name == "bullets":
        # Four cartridges, 4 texels wide with 2-texel gaps: texels 5..26, centered
        for i in range(4):
            c.rect(5 + 6 * i, 18, 8 + 6 * i, 31, YELLOW, 12)
            c.rect(5 + 6 * i, 16, 8 + 6 * i, 18, BRICK, 10)
    elif name == "shells":
        # A red box (texels 6..25) with four shell tops, 3 wide with 2-texel gaps (7..24)
        c.rect(6, 22, 25, 31, RED, 10)
        for i in range(4):
            c.rect(7 + 5 * i, 18, 9 + 5 * i, 22, YELLOW, 13)
    elif name == "shotgun":
        # Pump shotgun lying on its side, muzzle left (texels 1..30): barrel over the
        # magazine tube, a grooved wooden pump, steel receiver with a trigger guard, and a
        # wooden stock that drops toward the butt
        c.rect(1, 21, 19, 22, STEEL, 10)                # barrel
        c.put(2, 20, ramp_index(YELLOW, 13))            # bead sight
        c.rect(3, 23, 18, 24, STEEL, 6)                 # magazine tube
        c.rect(6, 23, 13, 25, BROWN, 10)                # pump
        for x in (8, 10, 12):
            c.rect(x, 23, x, 25, BROWN, 5)              # its grooves
        c.rect(18, 21, 23, 26, STEEL, 8)                # receiver
        c.rect(19, 27, 22, 28, STEEL, 5)                # trigger guard
        c.put(20, 27, T)
        c.put(21, 27, T)
        c.rect(24, 22, 30, 25, BROWN, 9)                # stock
        c.rect(26, 26, 30, 27, BROWN, 8)                # its lower edge, dropping
        c.rect(30, 22, 30, 27, BROWN, 4)                # butt
    elif name in ("key1", "key2"):
        ramp = BLUE if name == "key1" else RED
        c.ellipse(12, 22, 5, 5, ramp, 13)
        c.rect(16, 21, 28, 23, ramp, 12)
        c.rect(24, 24, 25, 27, ramp, 12)
    elif name in ("fireball_a", "fireball_b"):
        r = 9 if name == "fireball_a" else 11
        c.ellipse(16, 16, r, r, ORANGE, 13)
        c.ellipse(16, 16, r // 2, r // 2, YELLOW, 15)
    elif name in ("explosion_a", "explosion_b"):
        r = 12 if name == "explosion_a" else 15
        c.ellipse(16, 16, r, r, RED, 12)
        c.ellipse(16, 16, r - 5, r - 5, ORANGE, 14)
        c.ellipse(16, 16, 3, 3, YELLOW, 15)
    elif name == "rifle":
        # Lying on its side, muzzle left (texels 1..30): barrel with a darker muzzle tip and
        # the front sight, ribbed handguard, receiver with a carry handle, curved magazine, pistol
        # grip and stock
        c.rect(1, 23, 8, 24, STEEL, 8)                  # barrel
        c.rect(1, 23, 2, 24, STEEL, 5)                  # muzzle tip
        c.rect(5, 20, 5, 22, STEEL, 6)                  # front sight post
        c.rect(8, 21, 15, 26, STEEL, 7)                 # handguard
        for x in (10, 12, 14):
            c.rect(x, 22, x, 25, STEEL, 4)              # its ribs
        c.rect(15, 21, 22, 26, STEEL, 10)               # receiver
        c.rect(15, 18, 21, 18, STEEL, 9)                # carry handle
        c.rect(15, 19, 15, 20, STEEL, 7)                # on two posts
        c.rect(21, 19, 21, 20, STEEL, 7)
        c.rect(16, 27, 18, 29, STEEL, 5)                # magazine, curving forward
        c.rect(15, 30, 17, 31, STEEL, 5)
        c.rect(21, 27, 22, 30, STEEL, 6)                # pistol grip
        c.rect(23, 22, 30, 26, STEEL, 6)                # stock
        c.rect(30, 21, 30, 27, STEEL, 4)                # butt plate
    return c


def flash(c, cx, cy, rx, ry, core_rx, core_ry):
    """Muzzle flash: a yellow burst with an orange core, centered on (cx, cy). Flat shaded
    (no top-left light) so it stays symmetric about the gun's center line cx (31.5 for a
    gun whose barrel spans texels 31 and 32)."""
    for erx, ery, ramp in ((rx, ry, YELLOW), (core_rx, core_ry, ORANGE)):
        for y in range(int(cy - ery) - 1, int(cy + ery) + 2):
            for x in range(int(cx - erx) - 1, int(cx + erx) + 2):
                d = ((x - cx) / erx) ** 2 + ((y - cy) / ery) ** 2
                if d <= 1.0:
                    c.put(x, y, ramp_index(ramp, 14 if d > 0.75 else 15))


def weapon_frame(name):
    """First-person weapons seen from behind. A firing frame draws its muzzle flash first:
    the flash is beyond the muzzle, so the gun covers the part of it that overlaps."""
    c = Canvas(64, 64)
    if name.startswith("pistol"):
        # Upright pistol in a thumbs-forward two-handed grip, seen from behind: the right
        # (firing) hand high on the grip, its web right under the slide; the left (support)
        # hand's palm on the left grip panel, its fingers wrapped around the front over the
        # right hand's (out of sight); both thumbs forward along the left side of the frame;
        # the forearms meet in a V from the bottom corners
        if name == "pistol_fire":
            flash(c, 31.5, 13, 9, 8, 4, 3)
        c.limb(12, 63, 26, 50, 13, FLESH, 10)           # left forearm
        c.limb(55, 63, 41, 45, 14, FLESH, 9)            # right forearm
        c.rect(26, 20, 37, 32, STEEL, 8)                # slide
        c.rect(26, 20, 37, 21, STEEL, 12)               # light on its top
        c.rect(26, 16, 27, 20, STEEL, 6)                # rear sight, two posts
        c.rect(36, 16, 37, 20, STEEL, 6)
        c.rect(31, 15, 32, 19, STEEL, 13)               # front sight between them
        c.rect(28, 32, 35, 45, STEEL, 5)                # grip, mostly behind the hands
        c.ellipse(28.5, 39, 3.5, 6, FLESH, 9, 2)        # left palm heel on the grip
        c.ellipse(36.5, 39, 7, 7.5, FLESH, 10, 3)       # back of the right hand
        for y in (35, 39):                              # its knuckle creases
            c.rect(41, y, 42, y, FLESH, 6)
        c.ellipse(27.5, 45, 7, 6, FLESH, 11, 3)         # back of the left hand
        c.ellipse(25, 36, 2.2, 4.5, FLESH, 14, 4)       # right thumb, pointing forward
        c.rect(24, 32, 25, 32, FLESH, 15)               # its nail
        c.ellipse(21.5, 40.5, 2.2, 4.5, FLESH, 13, 4)   # left thumb beside it
        c.rect(21, 36, 22, 36, FLESH, 15)
    elif name.startswith("shotgun"):
        if name == "shotgun_fire":
            flash(c, 31.5, 15, 12, 10, 6, 5)           # barrels at 25..30 and 33..38
        drop = 6 if name == "shotgun_pump" else 0
        c.rect(25, 24 + drop, 30, 63, STEEL, 8)
        c.rect(33, 24 + drop, 38, 63, STEEL, 9)
        c.rect(23, 44 + drop, 40, 63, BROWN, 9)
        c.limb(14, 63, 26, 52 + drop, 10, FLESH, 10)
        c.limb(50, 63, 40, 54 + drop, 10, FLESH, 9)
    elif name.startswith("rifle"):
        # Seen from behind: long thin barrel, handguard, receiver with carry handle, two hands
        if name == "rifle_fire":
            flash(c, 31.5, 3, 9, 6, 5, 3)              # around the muzzle block (29..34),
                                                        # which hides its middle
        c.rect(30, 4, 33, 26, STEEL, 7)
        c.rect(29, 2, 34, 5, STEEL, 9)
        c.rect(27, 24, 36, 42, STEEL, 8)
        c.rect(26, 40, 37, 63, STEEL, 9)
        c.rect(29, 36, 34, 40, STEEL, 12)
        c.limb(16, 63, 27, 38, 9, FLESH, 10)
        c.limb(48, 63, 38, 54, 9, FLESH, 9)
    return c


def all_frames():
    """List of (canvas, kind) for the 57 frames in frame-id order."""
    frames = [(c, "monster") for c in monster_frames()]
    frames += [(item_frame(n), "item") for n in ITEM_FRAMES]
    frames += [(weapon_frame(n), "weapon") for n in WEAPON_FRAMES]
    assert len(frames) == 57
    return frames


def art_blob():
    """(blob bytes, frame table [(offset, width, height)]) for the flash image and the RTL."""
    blob = bytearray()
    table = []
    for c, _ in all_frames():
        table.append((len(blob), c.w, c.h))
        blob += bytes(c.column_major())
    assert len(blob) == 196608
    return bytes(blob), table
