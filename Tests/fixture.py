"""Generate a small game archive for the headless Swift tests."""
import struct
import sys
import zipfile


def pack(fmt, *values):
    return struct.pack("<" + fmt, *values)


def level(name, sprites, events, commands):
    data = pack("16s12xHBH", name, 33, 0, 0)
    data += pack("HH", 0, 1)  # No BSP nodes, one wall.
    data += pack("4BHI", 40, 8, 40, 16, 0, 1)
    data += pack("H", len(sprites))
    for x, y, tile in sprites:
        data += pack("3BH", x, y, tile, 0)
    data += pack("H", len(events))
    for tile, start, count in events:
        data += pack("I", tile | (start << 10) | (count << 19))
    data += pack("H", len(commands))
    for command in commands:
        data += pack("BII", *command)
    strings = [b"Welcome", b"Entry", b"/level01.bsp"]
    data += pack("H", len(strings))
    for string in strings:
        data += pack("H", len(string)) + string
    return data + bytes(256 + 2048)  # Collision flags, floor and ceiling tiles.


with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as archive:
    definitions = pack("H", 2)
    definitions += pack("HBBI16s", 10, 3, 24, 1, b"Key")
    definitions += pack("HBBI16s", 20, 1, 0, 256, b"Enemy")
    archive.writestr("entities.db", definitions)
    archive.writestr("mappings.bin", pack("8I", 1, 1, 1, 241, 0, 0, 0, 0) + bytes(242 * 2))
    archive.writestr("palettes.bin", pack("I16H", 32, 0, 31, 0x7E0, 0xF800, *([0] * 12)))
    archive.writestr("wtexels.bin", pack("I", 2048) + bytes([0x21]) * 2048)
    archive.writestr("stexels.bin", pack("I", 512) + bytes([0x33]) * 512)
    archive.writestr("bitshapes.bin", pack("3I4B", 132, 4096, 0, 16, 47, 16, 47) + bytes([255]) * 128)
    archive.writestr("intro.bsp", level(
        b"Entrance", [(20, 12, 10), (28, 12, 20)],
        [(33, 0, 2), (34, 2, 1), (36, 3, 1)],
        [(8, 0, 8 | 512), (4, 1, 8 | 512), (40, 1, 8), (2, 2, 8)],
    ))
    archive.writestr("level01.bsp", level(b"Sector", [], [], []))
