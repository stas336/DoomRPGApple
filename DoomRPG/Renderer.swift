import CoreGraphics
import Foundation

private let width = 256
private let height = 192

struct Renderer {
    /// How long the effects of an action stay on screen, in milliseconds.
    static let effectTime = 450
    private typealias Spot = (side: Double, distance: Double)
    private enum Blend { case none, add, spectre, fade(Int) }

    private let game: Game
    private let motion: Motion
    private let time, moved, elapsed: Int
    private let forwardX, forwardY, eyeX, eyeY: Double
    /// Empty when only looking around.
    private var pixels: [UInt32] = []
    private var depth = [Double](repeating: .infinity, count: width)
    private var seenWalls = Set<Int>()
    private var seenThings = Set<Int>()

    /// `time` drives looping animations. `elapsed` is the time on the game's clock,
    /// and `moved` counts from the start of `motion`.
    init(_ game: Game, time: Int = 0, elapsed: Int = 0, motion: Motion = Motion(), moved: Int = 0,
         angle: Double? = nil) {
        self.time = time
        self.elapsed = elapsed
        self.motion = motion
        self.moved = moved
        self.game = game
        let rest = Motion.rest(at: moved)
        var angle = angle
        var x = Double(game.here.x), y = Double(game.here.y)
        if let start = motion.camera, rest > 0 {
            x += (Double(start.position.x) - x) * rest
            y += (Double(start.position.y) - y) * rest
            // Turn the short way round.
            let turn = Double((start.direction - game.player.direction + 5) % 4 - 1)
            if turn != 0 { angle = angle ?? (Double(game.player.direction) + turn * rest) * .pi / 2 }
        }
        let direction = game.player.direction
        forwardX = angle.map { cos($0) } ?? [1, 0, -1, 0][direction]
        forwardY = angle.map { -sin($0) } ?? [0, -1, 0, 1][direction]
        // The camera sits a little behind the center of the tile.
        eyeX = x - 16 * forwardX
        eyeY = y - 16 * forwardY
    }

    mutating func render() -> CGImage? {
        pixels = [UInt32](repeating: 0, count: width * height)
        planes()
        drawScene()
        weapon()
        particles()
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: format), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Draws the walls and things, and tells the game what is visible.
    mutating func drawScene() {
        if !game.debug.skipLines { walls() }
        if !game.debug.skipSprites { sprites() }
        // Views along the way change nothing in the game.
        if moved >= motion.duration { game.see(walls: seenWalls, things: seenThings) }
    }

    private mutating func particles() {
        let scale = Double(width) / 128
        for particle in game.particles {
            guard let spot = particle.position(at: elapsed) else { continue }
            let x = Double(width) / 2 + spot.x * scale, y = Double(height) / 2 + spot.y * scale
            let radius = particle.size / 2 * scale
            if let gib = particle.gib, let image = game.resources.gibs, image.width >= 64, image.height >= 96 {
                let turn = (elapsed - particle.start) / 175 % 4
                let left = (particle.speedX > 0 ? 3 - turn : turn) * 16
                plot(x, y, radius) { dx, dy in
                    image.pixels[(left + Int(dx * 16)) * image.height + gib * 16 + Int(dy * 16)]
                }
            } else {
                plot(x, y, radius) { dx, dy in
                    (dx - 0.5) * (dx - 0.5) + (dy - 0.5) * (dy - 0.5) <= 0.25 ? particle.color : .max
                }
            }
        }
    }

    /// Fills a square from a function of the position within it, from 0 to 1.
    private mutating func plot(_ x: Double, _ y: Double, _ radius: Double, _ color: (Double, Double) -> UInt32) {
        let left = Int(x - radius), top = Int(y - radius), size = Int(radius * 2)
        for row in max(0, top)..<max(0, top, min(height, top + size)) {
            for column in max(0, left)..<max(0, left, min(width, left + size)) {
                let value = color((Double(column - left) + 0.5) / Double(size), (Double(row - top) + 0.5) / Double(size))
                if value != .max { pixels[row * width + column] = value }
            }
        }
    }

    private mutating func planes() {
        let world = game.world
        var textures = [Bitmap?](repeating: nil, count: 256)
        for id in Set(world.planes) { textures[Int(id)] = game.resources.texture(Int(id)) }
        for y in 0..<height {
            let ceiling = y < height / 2
            let z = ceiling ? 28.0 : 36.0
            let distance = Double(width) * z / Double(abs(2 * y - height) + 1)
            let step = distance * 2 / Double(width)
            var xWorld = eyeX + distance * (forwardX + forwardY)
            var yWorld = eyeY + distance * (forwardY - forwardX)
            for x in 0..<width {
                let u = Int(xWorld), v = Int(yWorld)
                let tile = ((v >> 6) & 31) * 32 + ((u >> 6) & 31)
                let id = Int(world.planes[tile + (ceiling ? 1024 : 0)])
                pixels[y * width + x] = textures[id]?.pixels[(v & 63) * 64 + (u & 63)]
                    ?? (ceiling ? world.ceiling : world.floor)
                xWorld -= forwardY * step
                yWorld += forwardX * step
            }
        }
    }

    private func project(_ x: Double, _ y: Double) -> Spot {
        let dx = x - eyeX, dy = y - eyeY
        return (dy * forwardX - dx * forwardY, dx * forwardX + dy * forwardY)
    }

    private mutating func walls() {
        for (index, line) in game.walls.enumerated() where !line.flags.has(0x20000000) {
            let opens = moved < motion.duration ? motion.doors[index] : nil
            guard !line.open || opens != nil else { continue }
            let rest = Motion.rest(at: moved)
            let door = Panel(line, open: opens.map { $0 ? 1 - rest : rest } ?? 0)
            let start = project(door.x1, door.y1), end = project(door.x2, door.y2)
            let frame = (time + line.texture * 3) >> 8 & 3
            guard start.distance > 0 || end.distance > 0,
                  let image = game.resources.texture(line.texture, frame: frame) else { continue }
            if span(image, from: start, to: end, columns: door.columns,
                    twoSided: line.flags.has(1), solid: true) {
                seenWalls.insert(index)
            }
        }
    }

    /// A wall, or a door that is partly open (from 0 to 1).
    private struct Panel {
        var x1, y1, x2, y2: Double
        var columns: (Int, Int)

        init(_ line: Wall, open: Double) {
            (x1, y1, x2, y2) = (Double(line.x1), Double(line.y1), Double(line.x2), Double(line.y2))
            let length = max(abs(line.x2 - line.x1), abs(line.y2 - line.y1))
            columns = line.flags.has(32768) ? (length, 0) : (0, length)
            guard open > 0 else { return }
            let secret = line.secret, vertical = line.flags.has(512), positive = line.flags.has(8)
            var slide = open
            if secret {
                // Secret doors first sink half a tile into the wall.
                let depth = min(1, open * 2) * (positive ? 32 : -32)
                if vertical { x1 += depth; x2 += depth } else { y1 += depth; y2 += depth }
                slide = max(0, open * 2 - 1)
            }
            // One end slides toward the other and takes the texture along.
            let dx = (x2 - x1) * slide, dy = (y2 - y1) * slide
            let shift = Int(Double(columns.1 - columns.0) * slide)
            if secret && vertical != positive {
                x2 -= dx
                y2 -= dy
                columns.0 += shift
            } else {
                x1 += dx
                y1 += dy
                columns.1 -= shift
            }
        }
    }

    /// Draws an upright image between two points and returns whether any of it was visible.
    private mutating func span(_ image: Bitmap, from a: Spot, to b: Spot, columns: (Int, Int),
                               twoSided: Bool = false, solid: Bool = false, blend: Blend = .none) -> Bool {
        let delta = b.side - a.side, dz = b.distance - a.distance
        let determinant = a.distance * delta - a.side * dz
        guard determinant > 0 || determinant < 0 && twoSided else { return false }
        let hidden = pixels.isEmpty || game.debug.skipStretch
        var visible = false
        for x in 0..<width {
            let ray = Double(2 * x + 1 - width) / Double(width)
            let divisor = delta - ray * dz
            guard divisor != 0 else { continue }
            let t = (ray * a.distance - a.side) / divisor
            let z = determinant / divisor
            // Decals share the depth of the wall behind them.
            guard t >= 0, t < 1, z >= 1, solid ? z < depth[x] : z <= depth[x] + 0.5 else { continue }
            if solid { depth[x] = z }
            visible = true
            if hidden { continue }
            let scale = Double(width) / (2 * z)
            let column = Int(Double(columns.0) + Double(columns.1 - columns.0) * t)
            draw(image, column: solid ? column & 63 : min(column, image.width - 1), x: x,
                 top: Double(height / 2) - 28 * scale, scale: scale, blend: blend)
        }
        return visible
    }

    private mutating func sprites() {
        var things = game.things
        let count = things.count
        for index in motion.monsters.keys where index < count {
            if let spot = motion.position(of: index, at: moved), moved < motion.duration { things[index].position = spot }
        }
        // Effects and missiles come after the things of the map.
        var extras = game.effects.compactMap { effect in
            effect.frame(at: elapsed).map { (thing: effect.thing, frame: $0, glows: effect.glows) }
        }
        if let volley = motion.volley {
            extras += volley.missiles(at: moved).map { ($0, 0, volley.missile?.glows == true) }
        }
        things += extras.map(\.thing)
        // Flat decals come first, then everything from back to front.
        let order = things.enumerated()
            .filter { !$0.element.hidden }
            .map { index, thing -> (index: Int, thing: Thing, depth: Double) in
                let bias = index >= count ? -0.02 : thing.dead ? 0.01 : thing.stats != nil ? -0.01 : 0
                let depth = project(Double(thing.x), Double(thing.y)).distance + bias
                return (index, thing, thing.info.has(0x800000) ? .infinity : depth)
            }
            .sorted { $0.depth > $1.depth }
        for (index, thing, _) in order {
            let extra = index < count ? nil : extras[index - count]
            let frame = extra?.frame ?? self.frame(of: thing, index)
            let id = thing.piled ? thing.id - 1 : thing.id
            let blend: Blend
            switch thing.definition {
            case _ where extra?.glows == true: blend = .add
            case _ where index < count && game.fade[index] != nil: blend = .fade(game.fade[index]!)
            case let definition? where definition.type == Kind.fire: blend = .add
            case let definition? where definition.spectre: blend = .spectre
            default: blend = !thing.textured && [136, 137, 144].contains(id) ? .add : .none
            }
            let visible = draw(thing, id: id, frame: frame, blend: blend)
            if visible && index < count { seenThings.insert(index) }
            // Lamps and torches glow.
            if !thing.textured, let glow = [135: 136, 140: 136, 131: 144][id] {
                _ = draw(thing, id: glow, frame: frame, blend: .add)
            }
        }
    }

    private func frame(of thing: Thing, _ index: Int) -> Int {
        if thing.stats != nil {
            if thing.dead { return 2 }
            if let volley = motion.volley, volley.attacker == index { return volley.posing(at: moved) ? volley.frame : 0 }
            if let frame = game.actorFrame[index] { return frame }
            let period = thing.definition?.subtype == Species.lostSoul ? 250 : 4000
            return (time + index * 397) / period % 2 * 3
        }
        if thing.info.has(0x80000000) { return (thing.info >> 9) & 15 }
        return thing.type == Kind.person ? (time + index * 256) / 6000 % 2 : (time + index * 8) / 250 % 4
    }

    private mutating func draw(_ thing: Thing, id: Int, frame: Int, blend: Blend) -> Bool {
        let resources = game.resources
        let picture = thing.textured ? resources.texture(id, frame: frame) : resources.sprite(id, frame: frame)
        guard let image = picture else { return false }
        let x = Double(thing.x), y = Double(thing.y), width = Double(image.width)
        if thing.flat {
            var direction = thing.info.has(0x80000) ? (1.0, 0.0) : thing.info.has(0x100000) ? (-1, 0)
                : thing.info.has(0x400000) ? (0, 1) : (0, -1)
            if thing.info.has(0x2000000) { direction = (-direction.0, -direction.1) }
            let start = project(x - 32 * direction.0, y - 32 * direction.1)
            let end = project(x + (width - 32) * direction.0, y + (width - 32) * direction.1)
            guard start.distance > 0 || end.distance > 0 else { return false }
            return span(image, from: start, to: end, columns: (0, image.width),
                        twoSided: thing.info.has(0x8000000), blend: blend)
        }
        let offsets = thing.piled ? [(16.0, 0.0), (-16, 0), (0, 16), (0, -16)] : [(0, 0)]
        var visible = false
        for offset in offsets {
            let spot = project(x + offset.0, y + offset.1)
            let distance = spot.distance - 16
            guard distance >= 4 else { continue }
            if span(image, from: (spot.side - 32, distance), to: (spot.side - 32 + width, distance),
                    columns: (0, image.width), blend: blend) { visible = true }
        }
        return visible
    }

    private mutating func weapon() {
        guard game.player.weapons != 0 else { return }
        let id = game.player.weapon, fired = motion.shot ? motion.volley?.posing(at: moved) == true : game.fired
        guard let image = game.resources.sprite(240 + id, frame: fired ? 1 : 0) else { return }
        let drop = fired ? (id == Weapon.bfg ? 5 : id >= Weapon.dog ? 8 : 0) : [25, 15, 15, 12, 15, 15, 15, 15, 13, 15, 15, 15][id]
        let scale = Double(width) / 128
        guard !game.debug.skipStretch else { return }
        let left = Int(Double(id == Weapon.axe || id >= Weapon.dog ? 52 : 32) * scale)
        for x in left..<min(width, left + Int(Double(image.width) * scale)) {
            draw(image, column: Int(Double(x - left) / scale), x: x,
                 top: Double(height) - Double(64 - drop) * scale, scale: scale)
        }
    }

    private mutating func draw(_ image: Bitmap, column: Int, x: Int, top: Double, scale: Double,
                               blend: Blend = .none) {
        let start = max(0, Int(top)), end = min(height, Int(top + Double(image.height) * scale))
        guard start < end else { return }
        for y in start..<end {
            let row = max(0, min(image.height - 1, Int((Double(y) - top) / scale)))
            let color = image.pixels[column * image.height + row]
            guard color != .max else { continue }
            let index = y * width + x
            switch blend {
            case .none: pixels[index] = color
            case .add: pixels[index] = combine(pixels[index]) { $0 + (color >> $1 & 255) }
            case .fade(let quarters):
                let part = UInt32(quarters)
                pixels[index] = combine(pixels[index]) { ($0 * (4 - part) + (color >> $1 & 255) * part) / 4 }
            case .spectre:
                let noise = UInt32.random(in: 0...7) * 8
                pixels[index] = combine(pixels[index]) { value, _ in value * 3 / 4 + noise }
            }
        }
    }

    /// Applies a function to each color channel, given its value and shift.
    private func combine(_ color: UInt32, _ change: (UInt32, UInt32) -> UInt32) -> UInt32 {
        [16, 8, 0].reduce(0) { $0 | min(255, change(color >> $1 & 255, $1)) << $1 }
    }
}
