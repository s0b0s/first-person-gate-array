"""Levels: readable room lists turned into tile words and actor lists.

Tile word (24 bits):
    3:0 wall_tex (0 open, 1..15 wall texture)   5:4 floor_tex   7:6 ceil_tex
    11:8 light   13:12 unused (0)   16:14 special   19:17 floor_h   22:20 ceil_h
    23 door orientation: 0 = door plane perpendicular to x (crossed moving in x),
       1 = perpendicular to y
Specials: 1 door, 2 locked door (the key the Boss carries), 4 exit switch (a wall tile you
"use"), 7 ramp; 3, 5 and 6 are not used.
Doors need walls on both sides across their axis, so they are only crossed along it
(check_doors()).

Heights: the renderer and the game read floor = floor_h * 8 units and ceiling = 64 -
ceil_h * 8 (render.py, game.py), and special 7 as a ramp; every level here is flat, so
floor_h and ceil_h are 0 and no tile is a ramp.

Level item in flash (level.binary()): 4096 tile words x 3 bytes little endian, start x u32,
start y u32 (Q6.16), start angle u16, actor count u16, then count x 8-byte actor records
(little endian, layout in actors.py), then the level number u8.
"""

import actors as A

SIZE = 64
WALL_CHARS = {1: "#", 2: "S", 3: "W", 4: "M", 5: "T", 6: "G", 7: "B", 8: "D"}
DOOR_TEX = 8
SWITCH_TEX = 9               # textures.exit_switch()
SP_DOOR, SP_LOCKED, SP_EXIT = 1, 2, 4
MAX_LEVEL_ACTORS = 30        # leave 2 actor slots free at the start for fireballs and dropped
                             # items; every pickup and every dead monster (no corpses) frees one


class Level:
    def __init__(self, name, number):
        self.name = name
        self.number = number
        self.wall = [[1] * SIZE for _ in range(SIZE)]   # [y][x] wall texture, 0 = open
        self.floor = [[0] * SIZE for _ in range(SIZE)]
        self.ceil = [[2] * SIZE for _ in range(SIZE)]
        self.light = [[10] * SIZE for _ in range(SIZE)]
        self.special = [[0] * SIZE for _ in range(SIZE)]
        self.door = [[None] * SIZE for _ in range(SIZE)]  # orientation 0 / 1
        self.start = (1.5, 1.5, 0)                        # x, y in tiles, angle 0..1023
        self.actors = []                                  # (x, y, type, kind)

    def zone(self, x0, y0, x1, y1, light=None, floor=None, ceil=None):
        """Floor, ceiling and light for x0..x1, y0..y1 (inclusive)."""
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                if light is not None:
                    self.light[y][x] = light
                if floor is not None:
                    self.floor[y][x] = floor
                if ceil is not None:
                    self.ceil[y][x] = ceil

    def room(self, x0, y0, x1, y1, walltex, light, floor=0, ceil=2):
        """Open x0..x1, y0..y1; the surrounding wall ring gets walltex."""
        for y in range(y0 - 1, y1 + 2):
            for x in range(x0 - 1, x1 + 2):
                inside = x0 <= x <= x1 and y0 <= y <= y1
                if inside:
                    self.wall[y][x] = 0
                elif self.wall[y][x] != 0:
                    self.wall[y][x] = walltex
        self.zone(x0 - 1, y0 - 1, x1 + 1, y1 + 1, light, floor, ceil)

    def corridor(self, x0, y0, x1, y1, light=10, floor=0, ceil=2):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.wall[y][x] = 0
        self.zone(x0, y0, x1, y1, light, floor, ceil)

    def pillar(self, x, y, walltex):
        self.wall[y][x] = walltex

    def add_door(self, x, y, orientation, special=SP_DOOR):
        self.wall[y][x] = DOOR_TEX
        self.door[y][x] = orientation
        self.special[y][x] = special

    def exit_switch(self, x, y):
        assert self.wall[y][x] != 0
        self.wall[y][x] = SWITCH_TEX
        self.special[y][x] = SP_EXIT

    def monster(self, x, y, typ, health=None):
        """health: starting health in place of the type's (test levels only)."""
        self.actors.append((x + 0.5, y + 0.5, typ, health or 0))

    def item(self, x, y, kind):
        self.actors.append((x + 0.5, y + 0.5, A.ITEM, kind))

    def check_doors(self):
        for y in range(SIZE):
            for x in range(SIZE):
                o = self.door[y][x]
                if o is None:
                    continue
                if o == 0:
                    across = [(x, y - 1), (x, y + 1)]
                    along = [(x - 1, y), (x + 1, y)]
                else:
                    across = [(x - 1, y), (x + 1, y)]
                    along = [(x, y - 1), (x, y + 1)]
                for cx, cy in across:
                    assert self.wall[cy][cx] != 0 and self.door[cy][cx] is None, \
                        "door at %d,%d needs walls at %d,%d" % (x, y, cx, cy)
                for cx, cy in along:
                    assert self.wall[cy][cx] == 0, "door at %d,%d needs open %d,%d" % (x, y, cx, cy)

    def check(self):
        self.check_doors()
        for i in range(SIZE):
            for x, y in ((i, 0), (i, SIZE - 1), (0, i), (SIZE - 1, i)):
                assert self.wall[y][x] != 0, "the map border must be solid"
        assert len(self.actors) <= MAX_LEVEL_ACTORS
        for x, y, _, _ in self.actors:
            assert self.wall[int(y)][int(x)] == 0, "actor inside a wall at %s,%s" % (x, y)

    def tile_words(self):
        """64 x 64 tile words, index y * 64 + x."""
        self.check()
        words = []
        for y in range(SIZE):
            for x in range(SIZE):
                w = self.wall[y][x] & 15
                w |= (self.floor[y][x] & 3) << 4
                w |= (self.ceil[y][x] & 3) << 6
                w |= (self.light[y][x] & 15) << 8
                w |= (self.special[y][x] & 7) << 14
                if self.door[y][x] is not None:
                    w |= (self.door[y][x] & 1) << 23
                words.append(w)
        return words

    def actor_records(self):
        """Initial actor records (64-bit ints), in level order."""
        recs = []
        for x, y, typ, kind in self.actors:
            if typ == A.ITEM:
                state = A.STATES.key[(A.ITEM, "idle")]
                health = kind
                flags = 1                       # active
            else:
                state = A.STATES.key[(typ, "stand")]
                health = kind or A.TYPES[typ].health
                flags = 1 | 2                   # active, solid
            timer = A.STATES.rows[state][1]
            recs.append(A.pack_actor(int(round(x * 1024)), int(round(y * 1024)), state, timer,
                                     health, typ, flags))
        return recs

    def binary(self):
        sx, sy, sa = self.start
        data = bytearray()
        for t in self.tile_words():
            data += bytes((t & 0xFF, (t >> 8) & 0xFF, (t >> 16) & 0xFF))
        data += int(round(sx * 65536)).to_bytes(4, "little")
        data += int(round(sy * 65536)).to_bytes(4, "little")
        data += (sa & 1023).to_bytes(2, "little")
        recs = self.actor_records()
        data += len(recs).to_bytes(2, "little")
        for r in recs:
            data += r.to_bytes(8, "little")
        data += bytes((self.number,))
        return bytes(data)

    def write_ascii(self, path):
        lines = ["%s, %d x %d. Start x=%.2f y=%.2f angle=%d" % ((self.name, SIZE, SIZE) + self.start),
                 "Legend: P start, . open, " + ", ".join("%s tex %d" % (c, t) for t, c in WALL_CHARS.items()) +
                 ", X exit switch, 1 locked door, m monster, i item",
                 "Light per tile is set by the rooms in level1() in tools/model/level.py.", ""]
        sx, sy, _ = self.start
        marks = {}
        for x, y, typ, kind in self.actors:
            marks[(int(x), int(y))] = "i" if typ == A.ITEM else "m"
        for y in range(SIZE):
            row = ""
            for x in range(SIZE):
                sp = self.special[y][x]
                if (x, y) == (int(sx), int(sy)):
                    row += "P"
                elif (x, y) in marks:
                    row += marks[(x, y)]
                elif sp == SP_EXIT:
                    row += "X"
                elif sp == SP_LOCKED:
                    row += "1"
                elif self.wall[y][x] == 0:
                    row += "."
                else:
                    row += WALL_CHARS.get(self.wall[y][x], "?")
            lines.append(row)
        with open(path, "w", encoding="ascii", newline="\n") as f:
            f.write("\n".join(lines) + "\n")


def level1():
    """The level: thirteen rooms in a row, each a little harder, ending in the Boss arena.
    The exit switch is in a small room behind a locked door in the arena's west wall; the
    Boss carries its key (Game.action, A_DIE), so the game ends at the switch, once the Boss
    is dead. No weapon lies on the floor: the Grunt in the second room drops the rifle and the
    first Grunt killed in the third room the shotgun (Game.grunt_drop). An armor and shells
    wait in the second room, a second armor in the cellar halfway.

        A start hall    B armory       C metal hall   D wooden room
        E blue hall     F slime hall   G brick room   H cellar
        I tech room     J metal hall   K blue room    L Brute den    M Boss arena
        N exit room
    Path: A B C D (east), E (south), F G H (west), I (south), J K L (east), M (south),
    N (west)."""
    lv = Level("Level 1", 1)
    lv.room(3, 3, 12, 10, 2, light=13)                         # A: start hall
    lv.room(17, 3, 26, 10, 5, light=12)                        # B: armory
    lv.room(31, 3, 42, 12, 4, light=11)                        # C: metal hall
    lv.pillar(35, 6, 6)
    lv.pillar(38, 10, 6)
    lv.room(47, 3, 60, 12, 3, light=7, floor=1, ceil=3)        # D: dark wooden room
    lv.room(50, 17, 60, 27, 7, light=14)                       # E: blue hall
    lv.room(32, 17, 45, 29, 6, light=6, floor=1, ceil=3)       # F: slime-green hall
    for px, py in ((36, 20), (41, 20), (36, 26), (41, 26)):
        lv.pillar(px, py, 6)
    lv.room(17, 16, 27, 27, 1, light=9)                        # G: brick room
    lv.room(3, 15, 12, 27, 3, light=8, floor=1, ceil=3)        # H: cellar
    lv.room(3, 32, 14, 44, 5, light=12)                        # I: tech room
    lv.room(19, 32, 31, 44, 4, light=10)                       # J: metal hall
    lv.pillar(23, 35, 6)
    lv.pillar(27, 41, 6)
    lv.room(36, 33, 46, 44, 7, light=13)                       # K: blue room
    lv.room(51, 32, 60, 43, 1, light=9)                        # L: Brute den
    lv.room(36, 48, 60, 60, 2, light=10)                       # M: Boss arena
    lv.room(28, 52, 31, 56, 7, light=14)                       # N: exit room
    for px, py in ((41, 52), (55, 52), (41, 57), (55, 57)):
        lv.pillar(px, py, 6)
    # Halls between the rooms (from wall ring to wall ring), each with a door
    for x0, y0, x1, y1, dx, dy, o in (
            (13, 6, 16, 6, 14, 6, 0),       # A - B
            (27, 7, 30, 7, 28, 7, 0),       # B - C
            (43, 8, 46, 8, 44, 8, 0),       # C - D
            (54, 13, 54, 16, 54, 14, 1),    # D - E
            (46, 22, 49, 22, 47, 22, 0),    # E - F
            (28, 23, 31, 23, 29, 23, 0),    # F - G
            (13, 21, 16, 21, 14, 21, 0),    # G - H
            (7, 28, 7, 31, 7, 29, 1),       # H - I
            (15, 38, 18, 38, 16, 38, 0),    # I - J
            (32, 38, 35, 38, 33, 38, 0),    # J - K
            (47, 38, 50, 38, 48, 38, 0),    # K - L
            (56, 44, 56, 47, 56, 45, 1)):   # L - M, into the Boss arena
        lv.corridor(x0, y0, x1, y1)
        lv.add_door(dx, dy, o)
    lv.corridor(32, 54, 34, 54)                                # M - N, locked: the Boss
    lv.add_door(35, 54, 0, SP_LOCKED)                         # carries the key
    lv.exit_switch(27, 54)                                     # west wall of the exit room
    lv.start = (5.5, 6.5, 0)
    # Enemies, room by room
    lv.monster(25, 4, A.GRUNT)                                 # B
    lv.monster(40, 4, A.GRUNT)                                 # C
    lv.monster(41, 11, A.GRUNT)
    lv.monster(58, 4, A.GRUNT)                                 # D
    lv.monster(57, 11, A.FIEND)
    lv.monster(52, 25, A.FIEND)                                # E
    lv.monster(59, 19, A.GRUNT)
    lv.monster(34, 18, A.GRUNT)                                # F
    lv.monster(43, 28, A.GRUNT)
    lv.monster(38, 23, A.FIEND)
    lv.monster(20, 20, A.BRUTE)                                # G
    lv.monster(5, 17, A.GRUNT)                                 # H
    lv.monster(10, 25, A.GRUNT)
    lv.monster(12, 42, A.FIEND)                                # I
    lv.monster(29, 34, A.BRUTE)                                # J
    lv.monster(21, 43, A.GRUNT)
    lv.monster(44, 35, A.GRUNT)                                # K
    lv.monster(40, 42, A.FIEND)
    lv.monster(56, 40, A.BRUTE)                                # L
    lv.monster(48, 56, A.BOSS)                                 # M: holds the exit room's key
    # Items: no weapons (Grunts drop them), the first armor in the second room
    lv.item(11, 4, A.I_BULLETS)                                # A
    lv.item(24, 9, A.I_ARMOR)                                  # B
    lv.item(18, 9, A.I_SHELLS)
    lv.item(49, 11, A.I_MEDIKIT)                               # D
    lv.item(59, 26, A.I_SHELLS)                                # E
    lv.item(44, 18, A.I_MEDIKIT)                               # F
    lv.item(4, 26, A.I_ARMOR)                                  # H
    lv.item(30, 43, A.I_MEDIKIT)                               # J
    return lv


def level_finale():
    """Test level for the game core (not in the game). The exit switch is in a closet east
    of the start, behind a locked door; a weak Boss (40 health) waiting south of the start
    carries its key, and a full-strength Boss waits one room further south. A short session
    covers the locked door refusing the player, the Boss's death giving the key, the door
    opening, the switch, the end screen, the way back to the title, a second level load, a
    death and a restart."""
    lv = Level("Finale test", 1)
    lv.room(4, 4, 10, 8, 2, light=13)                         # start room
    lv.room(13, 5, 14, 7, 7, light=14)                        # exit closet
    lv.room(4, 12, 14, 20, 4, light=10)                       # weak Boss room
    lv.room(4, 24, 14, 32, 3, light=10)                       # Boss room
    lv.corridor(7, 9, 7, 11)
    lv.add_door(7, 10, 1)
    lv.corridor(11, 6, 12, 6)
    lv.add_door(11, 6, 0, SP_LOCKED)                         # the Bosses carry its key
    lv.exit_switch(15, 6)                                     # east wall of the closet
    lv.corridor(7, 21, 7, 23)
    lv.add_door(7, 22, 1)
    lv.start = (5.5, 6.5, 0)
    lv.monster(9, 17, A.BOSS, health=40)
    lv.monster(9, 29, A.BOSS)
    lv.item(8, 5, A.I_MEDIKIT)
    return lv


LEVELS = [level1]
