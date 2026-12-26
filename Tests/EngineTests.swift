import Foundation

@main
struct EngineTests {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let resources = try Resources(data: data)
        let game = try Game(resources: resources)
        precondition(game.session.prompt?.text == "Welcome")
        precondition(resources.texture(0)?.pixels[0] == 0xff0000)
        game.respond()
        precondition(game.session.message == "Entry")
        game.act(.forward)
        precondition(game.player.keys == 2 && game.player.notes == ["Entry"])

        var renderer = Renderer(game)
        let image = renderer.render()!
        let pixels = image.dataProvider!.data! as Data
        precondition(pixels.count == 256 * 192 * 4)
        // The blue enemy sprite should cover the center of the viewport.
        precondition(pixels[4 * (96 * 256 + 128)] == 255)

        // Guarantee a hit and a kill regardless of the initial monster roll.
        game.player.stats.accuracy = 99
        game.player.stats.strength = 99
        game.act(.use)
        precondition(game.player.ammo[1] == 7 && game.world.things[1].dead)

        let save = try JSONEncoder().encode(game.session)
        let session = try JSONDecoder().decode(Session.self, from: save)
        let restored = try Game(resources: resources, saved: session)
        restored.act(.forward)
        restored.act(.forward)
        precondition(restored.session.map == "level01.bsp")
        restored.changeMap("intro.bsp", position: 0)
        precondition(restored.world.things[1].dead && restored.session.prompt == nil)
        print("Engine tests passed.")
    }
}
