"""Renderer goldens and the finale session, written by build_assets.py.

    ray4_maps.txt    tile maps of the poses: "M <level>" then 4096 hex tile words
    ray4_poses.txt   one pose per line (decimal): map level, px, py, angle, eye, door count,
                     (x y open) x 8
    ray4_spans.txt   per pose, per column: "C <pose> <col> <z> <spans> <clips> <rx> <ry>",
                     then one line per span "S kind y0 y1 e tex_id tex_col v0 tex_step light side"
                     (unused fields 0) and one per clip entry "L z top bot"
    frame4_<k>.txt   walls, floors and ceilings of pose k (240 lines of 640 hex digits)
    sprite4_cases.txt  like sprite_cases.txt, from the finale session, plus the clip lists
                     ("L <col> <n> (z top bot) x n" for every column with entries)
    game4_trace.txt  1,500-frame autopilot session on the finale test level
                     (level.level_finale(), loaded as level 1): the locked door, the Boss's
                     key, the exit switch and the end screen, back to the title, a second
                     load, a death and a restart; game2_trace.txt format

The levels are flat, so no column has clip entries; a closed window's clip entries would be
stored as (z, 1, 0) (render.Column.edge), so top and bottom fit in 8 bits.
"""

import build_assets as B
import golden2
import level as L
import render
import sprites

# The finale session (see golden2.autopilot): the locked door refuses the player; the weak
# Boss dies and gives its key; the locked door opens and the switch ends the level; then
# (after the end screen, the title and a second load) the weak Boss again and the strong
# one, which kills the player
FINALE_ROUTE = [(10.6, 6.5, "use"), (7.5, 7.0, None), (7.5, 9.7, "use"), (7.5, 13.0, None),
                (7.5, 8.0, None), (10.6, 6.5, "use"), (13.5, 6.5, None), (14.6, 6.5, "use"),
                (7.5, 7.0, None), (7.5, 9.7, "use"), (7.5, 13.0, None), (7.5, 21.6, "use"),
                (7.5, 26.0, None)]
FINALE_FACES = {2: "s", 9: "s", 11: "s"}
TRACE_FRAMES = 1500


def all_poses():
    """The level-1 poses (map level, Frame)."""
    return [(1, fr) for fr in B.test_poses(L.level1())]


def write_ray_goldens(golden, walls, flats, lights, preview=None):
    """Maps, poses, spans and frame images; returns (pose count, divider operand pairs)."""
    maps = {1: L.level1().tile_words()}
    with open(golden / "ray4_maps.txt", "w", encoding="ascii", newline="\n") as f:
        for n, tiles in sorted(maps.items()):
            f.write("M %d\n" % n)
            f.write(" ".join("%06X" % t for t in tiles) + "\n")
    poses = all_poses()
    pose_lines, span_lines = [], []
    divs = set()
    for k, (m, fr) in enumerate(poses):
        doors = list(fr.doors) + [(0, 0, 0)] * (render.DOORS_MAX - len(fr.doors))
        fields = [m, fr.px, fr.py, fr.angle, fr.eye, len(fr.doors)]
        for d in doors[:render.DOORS_MAX]:
            fields += list(d)
        pose_lines.append(" ".join(str(v) for v in fields))
        image, descs = render.render_frame(fr, maps[m], walls, flats, lights)
        with open(golden / ("frame4_%d.txt" % k), "w", encoding="ascii", newline="\n") as f:
            f.write("\n".join("".join("%02X" % p for p in image[y * 320:(y + 1) * 320])
                              for y in range(240)) + "\n")
        if preview is not None:
            preview(k, image)
        for d in descs:
            span_lines.append("C %d %d %d %d %d %d %d" % (k, d["col"], d["z"], len(d["spans"]),
                                                       len(d["clips"]), d["rx"], d["ry"]))
            divs.add((1 << 32, abs(d["rx"])))
            divs.add((1 << 32, abs(d["ry"])))
            for s in d["spans"]:
                if s["kind"] == render.WALL:
                    span_lines.append("S %d %d %d 0 %d %d %d %d %d %d" % (
                        s["kind"], s["y0"], s["y1"], s["tex_id"], s["tex_col"], s["v0"],
                        s["tex_step"], s["light"], s["side"]))
                else:
                    span_lines.append("S %d %d %d %d 0 0 0 0 0 0" % (s["kind"], s["y0"], s["y1"], s["e"]))
            for z, top, bot in d["clips"]:
                span_lines.append("L %d %d %d" % (z, top, bot))
            divs.update((render.N_LH, dd) for dd in d["edge_d"])
    with open(golden / "ray4_poses.txt", "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(pose_lines) + "\n")
    with open(golden / "ray4_spans.txt", "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(span_lines) + "\n")
    return len(poses), divs


def write_sprite_cases(path, records, frames_wanted, walls, flats, lights, blob, table):
    """Sprite engine cases from the finale session; includes each column's clip list."""
    out = []
    n = 0
    for k in frames_wanted:
        r = records[k]
        if not r["sprites"]:
            continue
        cx, cy, ang, eye = r["cam"]
        fr = render.Frame(cx, cy, ang, eye, r["doors"])
        base, descs = render.render_frame(fr, r["tiles"], walls, flats, lights)
        zwall = [d["z"] for d in descs]
        clips = [d["clips"] for d in descs]
        exp = list(base)
        spans, _ = sprites.draw_sprites(exp, r["sprites"], cx, cy, ang, eye, zwall, blob, table,
                                        lights, clips)
        out.append("C %d" % n)
        out.append("K %d %d %d %d" % (cx, cy, ang, eye))
        st = r["sprites"]
        out.append("P %d %s" % (len(st), " ".join("%d %d %d %d %d %d %d" % e for e in st)))
        out.append("Z " + " ".join(str(z) for z in zwall))
        for x in range(320):
            if clips[x]:
                out.append("L %d %d %s" % (x, len(clips[x]), " ".join("%d %d %d" % c for c in clips[x])))
        out.append("B")
        out.append(golden2.hex_image(base))
        out.append("E")
        out.append(golden2.hex_image(exp))
        out.append("Q %d %s" % (len(spans), " ".join("%d %d %d %d" % e for e in spans)))
        n += 1
    with open(path, "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    return n


def write_game_trace(path, assets):
    """The finale session; returns its per-frame records."""
    return golden2.write_trace(path, TRACE_FRAMES, assets, FINALE_ROUTE, FINALE_FACES,
                               [L.level_finale()])
