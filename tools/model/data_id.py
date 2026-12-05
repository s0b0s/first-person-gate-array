"""Content ID of the game data, so a bitstream only runs with the flash image built with it.

The RTL bakes in tables that must match the art and levels in flash (the art frame table, the
item and weapon frame numbers); a bitstream programmed without its game data would draw the
wrong frames. data_id() is a CRC-32 of the sprite art and every level item, folded to 16 bits
(never 0 or 1: older images hold 1 there as a format version).

    tools/flash_image/make_gamedata.py   writes it at byte 8 of the image header
    tools/model/build_assets.py          writes it as DATA_ID into rtl/pkg/game_tables_pkg.vhd
    rtl/game/asset_loader.vhd            refuses an image whose ID differs (load error: the
                                         RGB LED shows blue, status word 7 shows art status 2)
"""

import zlib


def data_id(art_blob, level_items):
    """art_blob: the sprite art bytes; level_items: the level binaries in flash order."""
    crc = zlib.crc32(art_blob)
    for item in level_items:
        crc = zlib.crc32(item, crc)
    ident = (crc ^ (crc >> 16)) & 0xFFFF
    return ident if ident > 1 else ident + 2
