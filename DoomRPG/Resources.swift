import Foundation

struct Definition: Codable {
    let type: Int
    let subtype: Int
    let parameter: Int
    let name: String
}

struct Wall: Codable {
    let x1, y1, x2, y2: Int
    var texture, flags: Int
    var open: Bool { flags & 64 != 0 }
    var locked: Bool { flags & 1024 != 0 }
    var door: Bool { flags & 24 != 0 }
    var tile: Int {
        let x = (x1 + x2) / 2 + (flags & 8192 != 0 ? 1 : flags & 16384 != 0 ? -1 : 0)
        let y = (y1 + y2) / 2 + (flags & 4096 != 0 ? 1 : flags & 2048 != 0 ? -1 : 0)
        return (y >> 6) * 32 + (x >> 6)
    }
}

struct Thing: Codable {
    var x, y, info: Int
    var definition: Definition?
    var stats: Stats?
    var attackIndex = 0
    var active = false
    var dead = false
    var hidden: Bool {
        get { info & 0x10000 != 0 }
        set { if newValue { info |= 0x10000 } else { info &= ~0x10000 } }
    }
    var tile: Int {
        let dx = info & 0x200000 != 0 ? -64 : info & 0x400000 != 0 ? 32 : 0
        let dy = info & 0x100000 != 0 ? -64 : info & 0x80000 != 0 ? 32 : 0
        return ((y + dy) >> 6) * 32 + ((x + dx) >> 6)
    }
    var id: Int { info & 511 }
    var solid: Bool {
        guard !dead && !hidden else { return false }
        switch definition?.type {
        case 1, 2, 7, 8, 9, 12, 14, 15: return true
        default: return info & 0x20000 != 0
        }
    }
}

struct Instruction: Codable {
    let op, argument: Int
    var mask: Int
}

struct Level: Codable {
    let name: String
    let spawn, direction: Int
    var floor, ceiling: UInt32
    let planes: [UInt8]
    var walls: [Wall] = []
    var things: [Thing] = []
    var events: [Int: Int] = [:]
    var commands: [Instruction] = []
    let strings: [String]
    let blocks: [UInt8]
    var visited = Set<Int>()
    var portal = false
    var portalMonster: Int?
    var spawnDelay = 0
    var couplingHealth: [Int: Int] = [:]

    init(_ data: [UInt8], file: String, definitions: [Int: Definition]) throws {
        var reader = Reader(data, file)
        name = try reader.string(16)
        func color() throws -> UInt32 {
            let red = try reader.byte()
            let green = try reader.byte()
            let blue = try reader.byte()
            return UInt32(red << 16 | green << 8 | blue)
        }
        floor = try color()
        ceiling = try color()
        try reader.take(6)
        spawn = try reader.short()
        direction = try reader.byte()
        guard spawn < 1024 else { throw DataError.invalid(file) }
        try reader.take(2)
        // Each BSP node occupies ten bytes. Ray intersections use the line list directly.
        try reader.take(try reader.short() * 10)
        for _ in 0..<(try reader.short()) {
            let x1 = try reader.byte() * 8
            let y1 = try reader.byte() * 8
            let x2 = try reader.byte() * 8
            let y2 = try reader.byte() * 8
            let texture = try reader.short()
            let flags = try reader.int()
            walls.append(Wall(x1: x1, y1: y1, x2: x2, y2: y2, texture: texture, flags: flags))
        }
        for _ in 0..<(try reader.short()) {
            let x = try reader.byte() * 8
            let y = try reader.byte() * 8
            let id = try reader.byte()
            let info = id | (try reader.short() << 16)
            let definition = definitions[id + (info & 0x40000 == 0 ? 0 : 305)]
            let stats = definition.flatMap { Stats.monster($0) }
            let attack = stats == nil ? 0 : Int.random(in: 0...1)
            things.append(Thing(x: x, y: y, info: info, definition: definition, stats: stats, attackIndex: attack))
        }
        for _ in 0..<(try reader.short()) {
            let event = try reader.int()
            events[event & 1023] = event
        }
        for _ in 0..<(try reader.short()) {
            commands.append(try Instruction(op: reader.byte(), argument: reader.int(), mask: reader.int()))
        }
        for event in events.values {
            guard ((event >> 10) & 511) + ((event >> 19) & 63) <= commands.count else {
                throw DataError.invalid(file)
            }
        }
        var text: [String] = []
        for _ in 0..<(try reader.short()) {
            let size = try reader.short()
            text.append(try reader.string(size))
        }
        strings = text
        blocks = try reader.take(256).flatMap { byte in
            [byte & 3, (byte >> 2) & 3, (byte >> 4) & 3, byte >> 6]
        }
        planes = Array(try reader.take(2048))
    }

    func text(_ index: Int) -> String {
        strings.indices.contains(index) ? strings[index] : ""
    }
}

struct Bitmap {
    let pixels: [UInt32]
    let width: Int
    let height: Int
}

final class Resources {
    let archive: Archive
    var definitions: [Int: Definition] = [:]
    private let walls, sprites: [(offset: Int, palette: Int)]
    private let textureIDs, spriteIDs: [Int]
    private let palettes: [UInt32]
    private let wallData, spriteData, shapes: [UInt8]
    private var textures: [Int: Bitmap] = [:]
    private var images: [Int: Bitmap] = [:]

    init(data: Data) throws {
        let archive = try Archive(data)
        self.archive = archive
        func reader(_ file: String) throws -> Reader {
            Reader(try archive.read(file), file)
        }
        var db = try reader("entities.db")
        for _ in 0..<(try db.short()) {
            let id = try db.short()
            let type = try db.byte()
            let subtype = try db.byte()
            let parameter = try db.int()
            let name = try db.string(16)
            definitions[id] = Definition(type: type, subtype: subtype, parameter: parameter, name: name)
        }
        var mapping = try reader("mappings.bin")
        let counts = try (0..<4).map { _ in try mapping.int() }
        guard counts.allSatisfy({ (1...65536).contains($0) }) else {
            throw DataError.invalid(mapping.name)
        }
        walls = try (0..<counts[0]).map { _ in (try mapping.int(), try mapping.int()) }
        sprites = try (0..<counts[1]).map { _ in (try mapping.int(), try mapping.int()) }
        textureIDs = try (0..<counts[2]).map { _ in try mapping.short() }
        spriteIDs = try (0..<counts[3]).map { _ in try mapping.short() }
        var colors = try reader("palettes.bin")
        let size = try colors.int()
        guard size <= colors.bytes.count - 4, size >= 32 else { throw DataError.invalid(colors.name) }
        palettes = try (0..<(size / 2)).map { _ in
            let value = try colors.short()
            let red = (value & 31) * 255 / 31
            let green = ((value >> 5) & 63) * 255 / 63
            let blue = (value >> 11) * 255 / 31
            return UInt32(red << 16 | green << 8 | blue)
        }
        wallData = try archive.read("wtexels.bin")
        spriteData = try archive.read("stexels.bin")
        shapes = try archive.read("bitshapes.bin")
        guard wallData.count >= 4, spriteData.count >= 4, shapes.count >= 4 else {
            throw DataError.invalid("texture data")
        }
    }

    func level(_ file: String) throws -> Level {
        try Level(archive.read(file), file: file, definitions: definitions)
    }

    private func pixel(_ data: [UInt8], _ index: Int, _ palette: Int) -> UInt32 {
        let pair = data[4 + index / 2]
        return palettes[palette + Int((pair >> ((index & 1) * 4)) & 15)]
    }

    func texture(_ id: Int, frame: Int = 0) -> Bitmap? {
        guard id >= 0 else { return nil }
        let base = textureIDs[min(id, textureIDs.count - 1)]
        let index = base + frame
        if let bitmap = textures[index] { return bitmap }
        guard walls.indices.contains(index) else { return nil }
        let entry = walls[index]
        guard entry.palette + 16 <= palettes.count, entry.offset / 2 + 2052 <= wallData.count else {
            return nil
        }
        let pixels = (0..<4096).map { pixel(wallData, entry.offset + $0, entry.palette) }
        let bitmap = Bitmap(pixels: pixels, width: 64, height: 64)
        textures[index] = bitmap
        return bitmap
    }

    func sprite(_ id: Int, frame: Int = 0) -> Bitmap? {
        guard id >= 0 else { return nil }
        let index = spriteIDs[min(id, spriteIDs.count - 1)] + frame
        if let bitmap = images[index] { return bitmap }
        guard sprites.indices.contains(index) else { return nil }
        let entry = sprites[index]
        var reader = Reader(shapes, "bitshapes.bin")
        reader.position = 4 + entry.offset
        guard let start = try? reader.int(), let bounds = try? reader.take(8),
              entry.palette + 16 <= palettes.count else { return nil }
        let box = bounds.map(Int.init)
        let left = box[4], right = box[5], top = box[6], bottom = box[7]
        guard left <= right, top <= bottom, right < 128, bottom < 128 else { return nil }
        let pitch = (bottom - top + 8) / 8
        guard let mask = try? reader.take((right - left + 1) * pitch) else { return nil }
        let extent = max(64, right + 1, bottom + 1)
        var pixels = [UInt32](repeating: .max, count: extent * extent)
        var cursor = start - (wallData.count - 4) * 2
        guard cursor >= 0 else { return nil }
        for x in left...right {
            for y in top...bottom {
                let row = y - top
                let byte = mask[mask.startIndex + (x - left) * pitch + row / 8]
                guard byte & (1 << (row % 8)) != 0 else { continue }
                guard 4 + cursor / 2 < spriteData.count else { return nil }
                pixels[x * extent + y] = pixel(spriteData, cursor, entry.palette)
                cursor += 1
            }
        }
        let bitmap = Bitmap(pixels: pixels, width: extent, height: extent)
        images[index] = bitmap
        return bitmap
    }
}
