"""Short scripted session for the system testbench (sim/tb_shooter_top.vhd).

The whole design runs from the 12 MHz oscillator, so each frame costs 16.8 ms of simulated
time and the 1500-frame autopilot session is far too long. This one reaches gameplay on
frame 1, then moves, turns, runs, fires (hitscan and sounds) and pauses.

write_system_trace(path, assets) writes, per frame k:
    F k <snapshot, 10 hex digits>        the input (played via the replay unit)
    G k <flow> <crc 8 hex> <sounds> <tint>
    E                                    then 240 lines of 640 hex digits: the frame as drawn
"""

import frame
import game as G

S = G.Snapshot

# One snapshot per frame
SESSION = [
    S(),                                # 0 title
    S(use=True),                        # 1 -> level 1 loads, playing
    S(),                                # 2 stand
    S(move=1),                          # 3 walk forward
    S(move=1, turn=40),                 # 4 walk and turn
    S(fire=True),                       # 5 shoot (fire edge): hitscan, sound
    S(move=1, strafe=1),                # 6 walk and strafe
    S(move=1, turn=-60, run=True),      # 7 run and turn back
    S(fire=True),                       # 8 shoot again
    S(menu=True),                       # 9 pause
    S(move=1),                          # 10 paused: the player stays put
    S(menu=True, turn=20),              # 11 resume
]


def write_system_trace(path, assets):
    g = G.Game()
    spans, zwall = [], [0xFFFF] * 320
    out = []
    flows = []
    for k, s in enumerate(SESSION):
        g.step(s, spans, zwall)
        image, spans, zwall = frame.render_game_frame(g, assets)
        out.append("F %d %010X" % (k, s.pack()))
        out.append("G %d %d %08X %d %d" % (k, g.flow, g.state_crc(), len(g.sounds), g.tint()))
        out.append("E")
        out.extend("".join("%02X" % p for p in image[y * 320:(y + 1) * 320]) for y in range(240))
        flows.append(g.flow)
    with open(path, "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    return flows
