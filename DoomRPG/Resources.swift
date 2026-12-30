import CoreGraphics
import Foundation
import ImageIO

extension Int {
    /// Whether any of these bits are set.
    func has(_ bits: Int) -> Bool { self & bits != 0 }
    mutating func set(_ bits: Int, _ on: Bool = true) { self = on ? self | bits : self & ~bits }
}

/// The original's entity types.
enum Kind {
    static let door = 0, monster = 1, person = 2, item = 3, supply = 4, weapon = 5, ammo = 6, portal = 7
    static let player = 8, wall = 9, fire = 10, lava = 11, breakable = 12, scenery = 14, fence = 15, ammoPile = 16
}

/// The kinds of breakable objects.
enum Breakable {
    static let barrel = 1, crate = 2, door = 3, coupling = 4
}

struct Definition: Codable {
    let type: Int
    let subtype: Int
    let parameter: Int
    let name: String

    func matches(_ type: Int, _ subtype: Int) -> Bool { self.type == type && self.subtype == subtype }
    var spectre: Bool { matches(Kind.monster, Species.pinky) && parameter == 640 }
    /// Power couplings are only vulnerable once the portal opens.
    var coupling: Bool { matches(Kind.breakable, Breakable.coupling) }
}

struct Point: Equatable {
    var x, y: Int

    static let directions = [Point(x: 1, y: 0), Point(x: 0, y: -1), Point(x: -1, y: 0), Point(x: 0, y: 1)]

    static func + (a: Point, b: Point) -> Point { Point(x: a.x + b.x, y: a.y + b.y) }
    static func * (a: Point, scale: Int) -> Point { Point(x: a.x * scale, y: a.y * scale) }

    static func center(_ tile: Int) -> Point { Point(x: tile % 32 * 64 + 32, y: tile / 32 * 64 + 32) }
    /// The nearest of the four directions to an angle, where 256 is a full turn.
    static func direction(_ angle: Int) -> Int { (angle + 32) / 64 & 3 }

    var tile: Int? { (0..<2048).contains(x) && (0..<2048).contains(y) ? uncheckedTile : nil }
    var uncheckedTile: Int { (y >> 6) * 32 + (x >> 6) }

    /// The same spot on the next tile in every direction.
    var neighbors: [Point] { Point.directions.map { self + $0 * 64 } }

    func square(to other: Point) -> Int {
        (x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)
    }
}

/// Anything on the map that can block, be hit, or be used.
protocol Entity {
    var definition: Definition? { get }
    var stats: Stats? { get }
    var type: Int? { get }
    var tile: Int { get }
    var position: Point { get }
}

struct Wall: Codable, Entity {
    let x1, y1, x2, y2: Int
    var texture, flags: Int
    var definition: Definition?
    /// Whether the line still blocks movement and shots.
    var linked = true
    var open: Bool { flags.has(64) }
    var locked: Bool { flags.has(1024) }
    var secret: Bool { !flags.has(4) }
    /// Whether the map shows it.
    var seen: Bool { flags.has(128) }
    var position: Point { Point(x: (x1 + x2) / 2, y: (y1 + y2) / 2) }
    var stats: Stats? { nil }
    var type: Int? { definition?.type ?? Kind.wall }
    var tile: Int {
        let x = flags.has(8192) ? 1 : flags.has(16384) ? -1 : 0
        let y = flags.has(4096) ? 1 : flags.has(2048) ? -1 : 0
        return (position + Point(x: x, y: y)).uncheckedTile
    }
}

struct Thing: Codable, Entity {
    var x, y, info: Int
    var definition: Definition?
    var stats: Stats?
    var attackIndex = 0
    var active = false
    var dead = false
    /// The corpse is gone, so it cannot be raised.
    var gibbed = false
    var dropped = false
    var split = false
    /// Whether the thing takes part in collision, targeting, and pickups.
    var linked = false
    var hidden: Bool {
        get { info.has(0x10000) }
        set { info.set(0x10000, newValue) }
    }
    /// Whether the map shows it.
    var seen: Bool {
        get { info.has(0x10000000) }
        set { info.set(0x10000000, newValue) }
    }
    var position: Point {
        get { Point(x: x, y: y) }
        set { (x, y) = (newValue.x, newValue.y) }
    }
    var tile: Int {
        let dx = info.has(0x200000) ? -64 : info.has(0x400000) ? 32 : 0
        let dy = info.has(0x100000) ? -64 : info.has(0x80000) ? 32 : 0
        return Point(x: x + dx, y: y + dy).uncheckedTile
    }
    var id: Int { info & 511 }
    var name: String { definition?.name ?? "" }
    /// The kind of monster, if it is one.
    var breed: Int? { stats == nil ? nil : definition?.subtype }
    var species: Species? { breed.map { Species.all[$0] } }
    var weapon: Weapon { Weapon.all[species?.weapons[attackIndex] ?? 0] }
    var awake: Bool { active && linked }
    /// A monster that hasn't seen the player yet.
    var asleep: Bool { stats != nil && linked && !active }
    var textured: Bool { info.has(0x40000) }
    /// Fences, signs, and other flat sprites face a fixed direction.
    var flat: Bool { info.has(0x780000) }
    /// Ammo boxes and similar items are piles of four.
    var piled: Bool { info.has(Self.pile) }
    static let pile = 0x4000000
    var type: Int? {
        definition?.type ?? (info.has(0x20000) ? id == 216 && !textured ? Kind.fence : Kind.scenery : nil)
    }
}

struct Instruction: Codable {
    let op, argument: Int
    var mask: Int
}

struct Level: Codable {
    let name: String
    let id, spawn, direction: Int
    var floor, ceiling: UInt32
    let planes: [UInt8]
    var walls: [Wall] = []
    var things: [Thing] = []
    var events: [Int: Int] = [:]
    var commands: [Instruction] = []
    let strings: [String]
    let blocks: [UInt8]
    var visited = Set<Int>()
    /// Lines that act as entities, by tile.
    private(set) var barriers: [Int: [Int]] = [:]
    var portal = false
    var portalMonster: Int?
    var spawnDelay = 0
    /// Remaining health by thing. Couplings are only vulnerable once the portal opens.
    var couplings: [Int: Int] = [:]
    var kronosMoved = false
    /// The Cyberdemon's death protects the player during the end sequence.
    var bossDefeated: Bool?

    init(_ data: [UInt8], file: String, definitions: [Int: Definition]) throws {
        var reader = Reader(data, file)
        name = try reader.string(16)
        floor = try reader.color()
        ceiling = try reader.color()
        try reader.take(5)
        id = try reader.byte()
        spawn = try reader.short()
        direction = try reader.byte()
        guard spawn < 1024 else { throw DataError.invalid(file) }
        try reader.take(2)
        // Each BSP node occupies ten bytes. Ray intersections use the line list directly.
        try reader.take(try reader.short() * 10)
        walls = try reader.list { reader in
            var ends = try (0..<4).map { _ in try reader.byte() * 8 }
            let texture = try reader.short()
            let flags = try reader.int()
            // Secret doors sit slightly inside the wall.
            if flags.has(768), flags.has(24) {
                let axis = flags.has(512) ? 0 : 1
                let offset = flags.has(8) ? 3 : -3
                ends[axis] += offset
                ends[axis + 2] += offset
            }
            let definition = definitions[305 + texture] ??
                (flags.has(24) ? Definition(type: Kind.wall, subtype: 0, parameter: 0, name: "Wall") : nil)
            return Wall(x1: ends[0], y1: ends[1], x2: ends[2], y2: ends[3],
                        texture: texture, flags: flags, definition: definition)
        }
        for (index, wall) in walls.enumerated() where wall.definition != nil {
            barriers[wall.tile, default: []].append(index)
        }
        things = try reader.list { reader in
            var thing = try Thing(x: reader.byte() * 8, y: reader.byte() * 8, info: reader.byte() | reader.short() << 16)
            // Decals are moved off the wall they are attached to.
            if thing.info.has(0x800000) {
                if thing.info.has(0x100000) { thing.y += 1 }
                else if thing.info.has(0x80000) { thing.y -= 1 }
                else if thing.info.has(0x200000) { thing.x += 1 }
                else if thing.info.has(0x400000) { thing.x -= 1 }
            }
            let id = thing.info & 255, scenery = thing.info.has(0x1000000)
            if (82...90).contains(id) && id % 2 == 0 { thing.info.set(Thing.pile) }
            thing.info.set(0x1000000, false)
            if !scenery {
                thing.definition = definitions[id + (thing.textured ? 305 : 0)]
                thing.stats = thing.definition.flatMap { Stats.monster($0) }
                thing.attackIndex = thing.stats == nil ? 0 : Int.random(in: 0...1)
                thing.linked = thing.type != nil && !thing.hidden
            }
            return thing
        }
        for event in try reader.list({ try $0.int() }) { events[event & 1023] = event }
        commands = try reader.list { try Instruction(op: $0.byte(), argument: $0.int(), mask: $0.int()) }
        let count = commands.count
        guard events.values.allSatisfy({ Script.commands(in: $0).upperBound <= count }) else {
            throw DataError.invalid(file)
        }
        strings = try reader.list { try $0.string($0.short()) }
        blocks = try reader.take(256).flatMap { byte in
            [byte & 3, (byte >> 2) & 3, (byte >> 4) & 3, byte >> 6]
        }
        planes = Array(try reader.take(2048))
    }

    /// Finding a path calls this thousands of times, so it reads the things in place instead of copying them.
    func linked(on tile: Int) -> [Int] {
        things.withUnsafeBufferPointer { things in
            things.indices.filter { things[$0].linked && things[$0].tile == tile }
        }
    }

    /// Whether a tile is solid.
    func blocked(_ tile: Int) -> Bool { blocks[tile] & 1 != 0 }

    func text(_ index: Int) -> String {
        strings.indices.contains(index) ? strings[index] : ""
    }
}

struct Bitmap {
    let pixels: [UInt32]
    let width: Int
    let height: Int

    /// A copy for drawing outside of the renderer.
    var image: CGImage? {
        var rows = [UInt32](repeating: 0, count: pixels.count)
        for x in 0..<width {
            for y in 0..<height {
                let color = pixels[x * height + y]
                if color != .max { rows[y * width + x] = color | 0xff000000 }
            }
        }
        return Bitmap.context(width, height, &rows)?.makeImage()
    }

    /// Pixels are 0xAARRGGBB.
    static func context(_ width: Int, _ height: Int, _ rows: inout [UInt32]) -> CGContext? {
        CGContext(data: &rows, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    }
}

final class Resources {
    let archive: Archive
    private var definitions: [Int: Definition] = [:]
    private var order: [Int] = []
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
            order.append(id)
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
            return rgb(red, green, blue)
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

    /// Finds the first matching entry in file order.
    func definition(_ type: Int, _ subtype: Int) -> (id: Int, value: Definition)? {
        for id in order {
            if let value = definitions[id], value.matches(type, subtype) { return (id, value) }
        }
        return nil
    }

    /// Pieces of a body: six rows of four 16-pixel frames.
    private(set) lazy var gibs = picture("gibs_16.bmp")

    /// Reads a BMP file, where magenta is transparent.
    func picture(_ file: String) -> Bitmap? {
        guard let bytes = try? archive.read(file),
              let source = CGImageSourceCreateWithData(Data(bytes) as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width, height = image.height
        var rows = [UInt32](repeating: 0, count: width * height)
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = Bitmap.context(width, height, &rows) else { return nil }
        context.draw(image, in: area)
        var pixels: [UInt32] = []
        for x in 0..<width {
            for y in 0..<height {
                let color = rows[y * width + x] & 0xffffff
                pixels.append(color & 0xf8f8f8 == 0xf800f8 ? .max : color)
            }
        }
        return Bitmap(pixels: pixels, width: width, height: height)
    }

    /// Finds an image, or its first frame when it isn't animated.
    private func find(_ id: Int, _ frame: Int, in ids: [Int], _ cache: inout [Int: Bitmap],
                      _ load: (Int) -> Bitmap?) -> Bitmap? {
        guard id >= 0 else { return nil }
        func image(_ index: Int) -> Bitmap? {
            if let bitmap = cache[index] { return bitmap }
            cache[index] = load(index)
            return cache[index]
        }
        let first = ids[min(id, ids.count - 1)]
        return image(first + frame) ?? image(first)
    }

    func texture(_ id: Int, frame: Int = 0) -> Bitmap? { find(id, frame, in: textureIDs, &textures, loadTexture) }
    func sprite(_ id: Int, frame: Int = 0) -> Bitmap? { find(id, frame, in: spriteIDs, &images, loadSprite) }

    private func pixel(_ data: [UInt8], _ index: Int, _ palette: Int) -> UInt32 {
        let pair = data[4 + index / 2]
        return palettes[palette + Int((pair >> ((index & 1) * 4)) & 15)]
    }

    private func loadTexture(_ index: Int) -> Bitmap? {
        guard walls.indices.contains(index) else { return nil }
        let entry = walls[index]
        guard entry.palette + 16 <= palettes.count, entry.offset / 2 + 2052 <= wallData.count else {
            return nil
        }
        let pixels = (0..<4096).map { pixel(wallData, entry.offset + $0, entry.palette) }
        return Bitmap(pixels: pixels, width: 64, height: 64)
    }

    private func loadSprite(_ index: Int) -> Bitmap? {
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
        return Bitmap(pixels: pixels, width: extent, height: extent)
    }
}
