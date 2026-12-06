"""Golden files for sound alerts and the ambush flag, written by build_assets.py.

game5a_trace.txt  scripted session on the directed alert map (level.level_alert(), map
                  level 10, build/level10.bin), game2_trace.txt format, plays as level 1.
                  Shot 1 wakes only the Grunt around the corner (not the one behind the
                  closed door, not the ambusher); the door opens (the far Grunt is out of
                  sight range); shot 2 wakes the far Grunt; the ambusher never wakes.
game5b_trace.txt  autopilot session on the Boss-key test map (level.level_boss(), map level
                  11, build/level11.bin), game2_trace.txt format, plays as every level. The
                  blue door refuses the player; the weak Boss dies and gives the blue key;
                  the door opens; the exit switch ends the level (score screen, then the
                  next level's briefing and load).
"""

import game as G
import golden2
import level as L

S = G.Snapshot


def alert_script():
    return [(1, S()), (1, S(use=True)), (1, S(use=True)),     # title, briefing, load
            (1, S(fire=True)),                                # shot 1
            (30, S()),
            (8, S(turn=32)),                                  # face south
            (60, S(move=1)),                                  # to the closed door
            (1, S(use=True)),                                 # open it
            (40, S()),
            (1, S(fire=True)),                                # shot 2, through the open door
            (20, S())]


def alert_frames():
    return sum(n for n, _ in alert_script())


def write_alert_trace(path, assets):
    lv = L.level_alert()
    return golden2.write_trace(path, 0, assets, levels=[lv, lv, lv], script=alert_script())


# The Boss-key session (see golden2.autopilot): the locked door, the Boss room south of the
# start, back to the now unlocked door, the exit switch in the closet
BOSS_ROUTE = [(10.6, 6.5, "use"), (7.5, 7.0, None), (7.5, 9.7, "use"), (7.5, 13.0, None),
              (7.5, 8.0, None), (10.6, 6.5, "use"), (13.5, 6.5, None), (14.6, 6.5, "use")]
BOSS_FACES = {2: "s"}
BOSS_FRAMES = 600


def write_boss_trace(path, assets):
    lv = L.level_boss()
    return golden2.write_trace(path, BOSS_FRAMES, assets, BOSS_ROUTE, BOSS_FACES, [lv, lv, lv])
