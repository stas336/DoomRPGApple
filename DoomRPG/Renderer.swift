import CoreGraphics
import Foundation

struct Renderer {
    static let width = 256
    static let height = 192
    private let width = Self.width
    private let height = Self.height
    private let game: Game
    private let frame: Int
    private let forwardX, forwardY, eyeX, eyeY: Double
    private var pixels = [UInt32](repeating: 0, count: width * height)
    private var depth = [Double](repeating: .infinity, count: width)

    init(_ game: Game, frame: Int = 0) {
        self.frame = frame
        self.game = game
        let direction = game.player.direction
        forwardX = [1, 0, -1, 0][direction]
        forwardY = [0, -1, 0, 1][direction]
        eyeX = Double(game.player.tile % 32 * 64 + 32)
        eyeY = Double(game.player.tile / 32 * 64 + 32)
    }

    mutating func render() -> CGImage? {
        planes()
        walls()
        sprites()
        weapon()
        if let color = game.particles {
            for _ in 0..<90 {
                let x = Int.random(in: 48...207), y = Int.random(in: 34...157)
                pixels[y * width + x] = color
                pixels[y * width + x + 1] = color
            }
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: format), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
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

    private func project(_ x: Int, _ y: Int) -> (side: Double, distance: Double) {
        let dx = Double(x) - eyeX, dy = Double(y) - eyeY
        return (dy * forwardX - dx * forwardY, dx * forwardX + dy * forwardY)
    }

    private mutating func walls() {
        for line in game.world.walls where !line.open {
            let a = project(line.x1, line.y1)
            let b = project(line.x2, line.y2)
            guard a.distance > 0 || b.distance > 0 else { continue }
            let delta = b.side - a.side
            let dz = b.distance - a.distance
            let determinant = a.distance * delta - a.side * dz
            guard determinant > 0 || (determinant < 0 && line.flags & 1 != 0) else { continue }
            let span = max(abs(line.x2 - line.x1), abs(line.y2 - line.y1))
            guard let image = game.resources.texture(line.texture) else { continue }
            for x in 0..<width {
                let ray = Double(2 * x + 1 - width) / Double(width)
                let divisor = delta - ray * dz
                guard divisor != 0 else { continue }
                let t = (ray * a.distance - a.side) / divisor
                let z = determinant / divisor
                guard t >= 0, t <= 1, z >= 1, z < depth[x] else { continue }
                depth[x] = z
                let column = Int(Double(span) * (line.flags & 32768 == 0 ? t : 1 - t)) & 63
                let scale = Double(width) / (2 * z)
                let top = Double(height / 2) - 28 * scale
                let start = max(0, Int(top))
                let end = min(height, Int(top + 64 * scale))
                for y in start..<end {
                    let row = max(0, min(63, Int((Double(y) - top) / scale)))
                    pixels[y * width + x] = image.pixels[column * 64 + row]
                }
            }
        }
    }

    private mutating func sprites() {
        let things = game.world.things + game.effects
        let visible = things.enumerated().compactMap { index, thing -> (Int, Thing, Double, Double)? in
            guard !thing.hidden else { return nil }
            let point = project(thing.x, thing.y)
            guard point.distance >= 4, abs(point.side) < point.distance + 64 else { return nil }
            return (index, thing, point.side, point.distance)
        }.sorted { $0.3 > $1.3 }
        for (index, thing, side, z) in visible {
            let frame = index >= game.world.things.count ? self.frame : thing.dead ? 2 :
                game.actorFrame[index] ?? ((thing.info >> 9) & 15)
            let id = (thing.info & 0x4000000 != 0 || (82...90).contains(thing.id) && thing.id % 2 == 0)
                ? thing.id - 1 : thing.id
            let image = thing.info & 0x40000 == 0
                ? game.resources.sprite(id, frame: frame) ?? game.resources.sprite(id)
                : game.resources.texture(id)
            guard let image else { continue }
            let scale = Double(width) / (2 * z)
            draw(image, left: Double(width / 2) + (side - 32) * scale,
                 top: Double(height / 2) - 28 * scale, scale: scale, z: z)
        }
    }

    private mutating func weapon() {
        guard game.player.weapons != 0 else { return }
        let id = game.player.weapon
        let frame = game.fired ? 1 : 0
        guard let image = game.resources.sprite(240 + id, frame: frame) else { return }
        let offset = game.fired ? (id == 8 ? 5 : 0) : [25, 15, 15, 12, 15, 15, 15, 15, 13, 15, 15, 15][id]
        let scale = Double(width) / 128
        let left = (!game.fired && (id == 0 || id >= 9)) || (game.fired && id >= 9) ? 20 * scale : 0
        draw(image, left: left, top: Double(height) - Double(64 - offset) * scale, scale: scale, z: 0)
    }

    private mutating func draw(_ image: Bitmap, left: Double, top: Double, scale: Double, z: Double) {
        let start = max(0, Int(left))
        let end = min(width, Int(left + Double(image.width) * scale))
        let upper = max(0, Int(top))
        let lower = min(height, Int(top + Double(image.height) * scale))
        guard start < end, upper < lower else { return }
        for x in start..<end where z < depth[x] {
            let column = min(image.width - 1, max(0, Int((Double(x) - left) / scale)))
            for y in upper..<lower {
                let row = min(image.height - 1, max(0, Int((Double(y) - top) / scale)))
                let color = image.pixels[column * image.height + row]
                if color != .max { pixels[y * width + x] = color }
            }
        }
    }
}
