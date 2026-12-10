"""Save frames as PNG images, to look at what the game draws.

    python tools/model/view_frames.py session <frame> [<frame> ...]
        Plays the game session of the golden trace (golden2.play_session) in the model and
        saves the chosen frames as build/preview/session_<frame>.png. The model draws exactly
        what the RTL draws (the testbenches compare them pixel for pixel).

    python tools/model/view_frames.py file <frames.txt> [<name>]
        Frames stored as hex text: every 240 consecutive lines of 640 hex digits are one frame.
        That is the format of the frames the system testbench reads back from its simulated
        SRAM (build/sim/tb_shooter_top*_rtl_frames.txt, saved there by scripts/run_sim.py: the
        RTL's own output with the level loaded from the simulated flash; the art is copied
        from it in the BOOT_ART=true run and preloaded from build/art.bin in the
        BOOT_ART=false run) and of the model's frames in sim/golden/system_trace.txt.
        Saved as build/preview/<name>_<k>.png (name defaults to the file name).

Colors are the palette's 18-bit colors scaled to 8 bits per channel; on a monitor the game
dithers them down to 4 bits per channel, so the board shows slight banding, the same content.
Images are scaled x2 (640 x 480, as on the monitor).
"""

import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "build" / "preview"
W, H = 320, 240


def write_png(path, indices, pal, scale=2):
    rows = []
    for y in range(H):
        row = bytes(c * 4 for x in range(W) for _ in range(scale) for c in pal[indices[y * W + x]])
        rows += [b"\x00" + row] * scale

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W * scale, H * scale, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(b"".join(rows), 6)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)
    print("wrote", path)


def frames_in_file(path):
    """Every run of 240 lines of 640 hex digits, as lists of 76,800 palette indices."""
    frames, run = [], []
    for line in Path(path).read_text(encoding="ascii").splitlines():
        line = line.strip()
        if len(line) == 2 * W and all(c in "0123456789ABCDEFabcdef" for c in line):
            run.append(line)
            if len(run) == H:
                frames.append([int(r[2 * x:2 * x + 2], 16) for r in run for x in range(W)])
                run = []
        else:
            run = []
    return frames


def main():
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import palette
    pal = palette.palette()
    if len(sys.argv) >= 3 and sys.argv[1] == "file":
        name = sys.argv[3] if len(sys.argv) > 3 else Path(sys.argv[2]).stem
        frames = frames_in_file(sys.argv[2])
        if not frames:
            sys.exit("no frames found in %s" % sys.argv[2])
        for k, image in enumerate(frames):
            write_png(OUT / ("%s_%d.png" % (name, k)), image, pal)
    elif len(sys.argv) >= 3 and sys.argv[1] == "session":
        import art
        import golden2
        import textures
        wanted = sorted(int(a) for a in sys.argv[2:])
        assets = (textures.wall_textures(), textures.flat_textures(), palette.light_table(pal)) + art.art_blob()
        for k, g, s, image, spans, zwall in golden2.play_session(wanted[-1] + 1, assets):
            if k in wanted:
                write_png(OUT / ("session_%d.png" % k), image, pal)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
