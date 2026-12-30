"""Generate a small game archive for the headless Swift tests."""
import struct
import sys
import zipfile


def pack(fmt, *values):
    return struct.pack("<" + fmt, *values)


def level(name, number, sprites, events, commands, spawn=33, walls=((40, 8, 40, 16, 0, 1),)):
    data = pack("16s11xBHBH", name, number, spawn, 0, 0)
    data += pack("HH", 0, len(walls))  # No BSP nodes.
    for wall in walls:
        data += pack("4BHI", *wall)
    data += pack("H", len(sprites))
    for x, y, tile, flags in sprites:
        data += pack("3BH", x, y, tile, flags)
    data += pack("H", len(events))
    for tile, start, count in events:
        data += pack("I", tile | (start << 10) | (count << 19))
    data += pack("H", len(commands))
    for command in commands:
        data += pack("BII", *command)
    strings = [b"Welcome", b"Entry", b"/level01.bsp", b"/endgame.bsp"]
    data += pack("H", len(strings))
    for string in strings:
        data += pack("H", len(string)) + string
    return data + bytes(256 + 2048)  # Collision flags, floor and ceiling tiles.


def bitmap(width, height, color):
    """An indexed BMP with a magenta, transparent left column."""
    row = (b"\0" + b"\1" * (width - 1)).ljust((width + 3) // 4 * 4, b"\0")
    palette = bytes([255, 0, 255, 0]) + bytes([*color, 0]) + bytes(254 * 4)
    size = 1078 + len(row) * height
    return (b"BM" + pack("IHHI", size, 0, 0, 1078) + pack("IiiHHIIiiII", 40, width, height, 1, 8, 0, 0, 0, 0, 256, 0) +
            palette + row * height)


with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as archive:
    entities = [
        (10, 3, 24, 1, b"Key"), (20, 1, 0, 256, b"Enemy"), (21, 1, 1, 294, b"Hound"),
        (30, 12, 2, 0xffff, b"Crate"), (31, 12, 1, 0xffff, b"Barrel"), (32, 10, 0, 0, b"Fire"),
        (40, 3, 20, 5, b"Health"), (41, 3, 21, 5, b"Armor"), (315, 0, 2, 0, b"Door"),
        (320, 12, 3, 0xffff, b"Jammed Door"),
    ]
    definitions = pack("H", len(entities))
    for entity in entities:
        definitions += pack("HBBI16s", *entity)
    archive.writestr("entities.db", definitions)
    archive.writestr("mappings.bin", pack("8I", 1, 1, 1, 241, 0, 0, 0, 0) + bytes(242 * 2))
    archive.writestr("palettes.bin", pack("I16H", 32, 0, 31, 0x7E0, 0xF800, *([0] * 12)))
    archive.writestr("wtexels.bin", pack("I", 2048) + bytes([0x21]) * 2048)
    archive.writestr("stexels.bin", pack("I", 512) + bytes([0x33]) * 512)
    archive.writestr("bitshapes.bin", pack("3I4B", 132, 4096, 0, 16, 47, 16, 47) + bytes([255]) * 128)
    archive.writestr("intro.bsp", level(
        b"Entrance", 1, [(20, 12, 10, 0), (28, 12, 20, 0)],
        [(33, 0, 2), (34, 2, 1), (36, 3, 1)],
        [(8, 0, 8 | 512), (4, 1, 8 | 512), (40, 1, 8), (2, 2, 8)],
    ))
    archive.writestr("level01.bsp", level(b"Sector", 3, [], [], []))
    # A row with a door two tiles ahead, a jammed door behind it, and a fence on another row.
    archive.writestr("arena.bsp", level(
        b"Arena", 4, [(20, 80, 50, 0x0012)],
        [(163, 0, 1), (289, 1, 1)],
        [(6, 0, 256), (2, 0x80000003, 256)],
        spawn=162,
        walls=[(28, 40, 28, 48, 10, 4), (44, 40, 44, 48, 15, 4)],
    ))
    archive.writestr("junction.bsp", level(b"Junction", 2, [], [], []))
    archive.writestr("endgame.bsp", level(
        b"Cast", 13, [(12, 228, 20, 0), (20, 228, 21, 0)], [], [], spawn=330, walls=[],
    ))
    archive.writestr("gibs_16.bmp", bitmap(64, 96, (0, 0, 200)))
