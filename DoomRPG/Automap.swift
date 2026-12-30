import SwiftUI

struct Automap: View {
    @ObservedObject var console: Console
    let game: Game

    var body: some View {
        Canvas { context, size in
            // Draw in map units, where a tile is 64 wide.
            let scale = min(size.width, size.height) / 2048
            context.translateBy(x: (size.width - 2048 * scale) / 2, y: 0)
            context.scaleBy(x: scale, y: scale)
            func square(_ tile: Int, _ size: Int, _ color: Color) {
                let center = Point.center(tile)
                let area = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
                context.fill(Path(area), with: .color(color))
            }
            func line(_ a: Point, _ b: Point, _ color: Color) {
                let path = Path { $0.addLines([a, b].map { CGPoint(x: $0.x, y: $0.y) }) }
                context.stroke(path, with: .color(color), lineWidth: 1 / scale)
            }
            let red = Color(red: 0.8, green: 0, blue: 0)
            let visited = game.world.visited
            let entrances = Set(game.walls.filter { $0.texture == 7 }.compactMap(\.position.tile))
            for tile in visited where !game.world.blocked(tile) {
                square(tile, 64, entrances.contains(tile) ? .orange : Color(red: 0.4, green: 0, blue: 0))
            }
            for thing in game.things where thing.linked {
                if thing.type == Kind.person, visited.contains(thing.tile) {
                    square(thing.tile, 32, .green)
                } else if thing.type == Kind.scenery || thing.type == Kind.fence, thing.seen, thing.flat {
                    let half = thing.info.has(0x180000) ? Point(x: 32, y: 0) : Point(x: 0, y: 32)
                    line(thing.position + half * -1, thing.position + half, thing.textured ? red : red.opacity(0.66))
                }
            }
            for wall in game.walls where wall.seen && !wall.open {
                line(Point(x: wall.x1, y: wall.y1), Point(x: wall.x2, y: wall.y2), wall.secret ? red : .yellow)
            }
            context.translateBy(x: CGFloat(game.here.x), y: CGFloat(game.here.y))
            context.rotate(by: .degrees(-90 * Double(game.player.direction)))
            let arrow = Path { $0.addLines([CGPoint(x: 32, y: 0), CGPoint(x: -32, y: 32), CGPoint(x: -32, y: -32)]) }
            context.fill(arrow, with: .color(.green))
        }
    }
}
