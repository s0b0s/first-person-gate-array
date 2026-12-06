"""Build build/gamedata.bin, the game-data image placed in flash at 0x220000.

Layout (little endian, offsets from the start of the image):

    0x0000  8 bytes   magic "FPGADATA" (the bring-up page shows these bytes)
    0x0008  u16       data ID (tools/model/data_id.py): the asset loader only accepts the image
                      built together with its bitstream
    0x000A  u16       number of directory entries N
    0x000C  N x 12    directory: u32 id, u32 offset, u32 length
    ...               items, each aligned to 256 bytes

Items:
    id 0       test pattern, 4096 bytes, byte i = (7 * i + 3) mod 256 (UART read tests)
    id 1..3    levels 1..3 (tools/model/level.py Level.binary()): 4096 tile words of 3 bytes,
               little endian, index y * 64 + x; start x, start y (u32, Q6.16), start angle
               (u16); actor count (u16) and that many 8-byte actor records; level number (u8)
    id 4       the flat first maze that game_top loads (level.level_maze(), same format)
    id 8       sprite art, 196,608 bytes, column-major frames (tools/model/art.py)
    id 16..33  sound effects 0..17, 11,025 Hz 8-bit unsigned (tools/model/audio.py)
    id 40..42  music loops for levels 1..3, 11,025 Hz 8-bit unsigned

Must stay under 1,966,080 bytes (0x220000 to the end of the 4 MB flash). scripts/build.tcl
appends it after the bitstream when it exists.

Usage: python tools/flash_image/make_gamedata.py
"""

import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
OUT = ROOT / "build" / "gamedata.bin"
MAX_BYTES = 0x400000 - 0x220000
ITEM_ALIGN = 256

ID_TEST_PATTERN = 0
ID_LEVEL = 1          # + level number - 1
ID_MAZE = 4           # game_top's flat maze
ID_ART = 8
ID_SOUND = 16         # + sound id
ID_MUSIC = 40         # + level - 1


def test_pattern():
    return bytes((7 * i + 3) & 0xFF for i in range(4096))


def build(items, ident):
    header_len = 12 + 12 * len(items)
    offset = (header_len + ITEM_ALIGN - 1) // ITEM_ALIGN * ITEM_ALIGN
    directory = b""
    body = b""
    for item_id, data in items:
        directory += struct.pack("<III", item_id, offset, len(data))
        pad = (-len(data)) % ITEM_ALIGN
        body += data + b"\xFF" * pad
        offset += len(data) + pad
    header = b"FPGADATA" + struct.pack("<HH", ident, len(items)) + directory
    header += b"\xFF" * ((-len(header)) % ITEM_ALIGN)
    image = header + body
    assert len(image) <= MAX_BYTES, "game data too large: %d bytes" % len(image)
    return image


def main():
    sys.path.insert(0, str(ROOT / "tools" / "model"))
    import art
    import data_id
    import audio
    import level
    items = [(ID_TEST_PATTERN, test_pattern())]
    levels = [make().binary() for make in level.LEVELS]
    for n, data in enumerate(levels):
        items.append((ID_LEVEL + n, data))
    items.append((ID_MAZE, level.level_maze().binary()))
    art_data = art.art_blob()[0]
    items.append((ID_ART, art_data))
    for sid, blob in enumerate(audio.sound_blobs()):
        items.append((ID_SOUND + sid, blob))
    for n, blob in enumerate(audio.music_blobs()):
        items.append((ID_MUSIC + n, blob))
    image = build(items, data_id.data_id(art_data, levels))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(image)
    print("wrote %s, %d bytes" % (OUT.relative_to(ROOT), len(image)))


if __name__ == "__main__":
    main()
