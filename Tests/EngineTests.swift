import Foundation

@main
struct EngineTests {
    static let resources = try! Resources(data: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))

    static func main() throws {
        try playthrough()
        try doors()
        try fences()
        try events()
        try scriptedMovement()
        try jumps()
        try motion()
        try volleys()
        try interactions()
        try combat()
        try specialEncounters()
        try death()
        try endgame()
        cinema()
        try particles()
        try cheats()
        try records()
        print("Engine tests passed.")
    }

    /// Starts in the test arena with a player who always hits.
    static func arena() throws -> Game {
        let game = try Game(resources: resources)
        game.session.scene = nil
        game.changeMap(Exit(map: "arena.bsp"))
        game.player.stats.accuracy = 99
        game.player.stats.strength = 99
        precondition(game.session.map == "arena.bsp" && game.session.ready)
        return game
    }

    @discardableResult
    static func add(_ id: Int, _ tile: Int, to game: Game) -> Int {
        let spot = Point.center(tile)
        let types = [20: (1, 0), 21: (1, 1), 30: (12, 2), 31: (12, 1), 32: (10, 0)]
        let definition = resources.definition(types[id]!.0, types[id]!.1)!.value
        game.world.things.append(Thing(x: spot.x, y: spot.y, info: id, definition: definition,
                                       stats: Stats.monster(definition), linked: true))
        return game.world.things.count - 1
    }

    static func playthrough() throws {
        let game = try Game(resources: resources)
        precondition(resources.texture(0)?.pixels[0] == 0xff0000)
        // Nothing happens until the prologue is over.
        precondition(game.session.scene == .prologue && game.session.prompt == nil)
        game.finishScene()
        precondition(game.session.prompt?.text == "Welcome")
        game.respond()
        precondition(game.session.message == "Entry" && game.session.ready)
        // Keep the enemy centered for the pixel check. Turn timing is tested separately.
        game.debug.aiOff = true
        game.act(.forward)
        game.debug.aiOff = false
        precondition(game.player.keys == 2 && game.player.notes == ["Entry"])

        var renderer = Renderer(game)
        let pixels = renderer.render()!.dataProvider!.data! as Data
        precondition(pixels.count == 256 * 192 * 4)
        // The blue enemy sprite should cover the center of the viewport.
        precondition(pixels[4 * (96 * 256 + 128)] == 255)
        // Monsters wake up when they are seen.
        precondition(game.world.things[1].active)

        // Guarantee a hit and a kill regardless of the initial monster roll.
        game.player.stats.accuracy = 99
        game.player.stats.strength = 99
        game.act(.use)
        precondition(game.player.ammo[1] == 7 && game.world.things[1].dead)

        let save = try JSONEncoder().encode(game.session)
        let restored = try Game(resources: resources, saved: JSONDecoder().decode(Session.self, from: save))
        precondition(restored.world.things[1].dead)
        while restored.session.prompt != nil { restored.respond() }
        restored.act(.forward)
        restored.act(.forward)
        precondition(restored.session.map == "level01.bsp")
        // Sectors start over on every visit.
        restored.changeMap(Exit(map: "intro.bsp"))
        precondition(!restored.world.things[1].dead && restored.session.prompt?.text == "Welcome")
    }

    static func doors() throws {
        let game = try arena()
        game.act(.forward)
        precondition(game.player.tile == 162 && game.player.moves == 0)
        game.act(.forward, onMap: true)
        precondition(game.player.tile == 162 && game.player.moves == 1)
        // Opening a door with a script costs a turn.
        game.act(.use)
        precondition(game.world.walls[0].open && game.player.moves == 2)
        game.act(.forward)
        game.act(.forward)
        precondition(game.player.tile == 164 && game.player.moves == 4)
        // Destroying a jammed door clears the way for good.
        game.player.weapon = 0
        game.player.weapons |= 1
        // The axe misses now and then.
        for _ in 0..<20 where game.world.walls[1].linked { game.act(.use) }
        precondition(!game.world.walls[1].linked)
        game.act(.forward)
        game.act(.forward)
        precondition(game.player.tile == 166)
    }

    static func fences() throws {
        let game = try arena()
        game.world.things[0].info = 50 | 0x20000 | 0x200000
        game.world.things[0].x = 2 * 64 + 64
        game.world.things[0].y = 12 * 64 + 32
        game.world.things[0].linked = true
        game.player.tile = 12 * 32 + 2
        game.act(.forward)
        precondition(game.player.tile == 12 * 32 + 2)
        game.act(.backward)
        precondition(game.player.tile == 12 * 32 + 1)
    }

    static func events() throws {
        // Leaving a tile reports the direction of travel.
        for (action, flag, tile) in [(Action.forward, 32, 331), (.strafeLeft, 16, 298),
                                     (.backward, 128, 329), (.strafeRight, 64, 362)] {
            let game = try arena()
            game.player.tile = 330
            let command = game.world.commands.count
            game.world.commands.append(Instruction(op: 21, argument: 2 | 5 << 8, mask: flag))
            game.world.events[330] = 330 | command << 10 | 1 << 19
            game.act(action)
            precondition(game.player.tile == tile && game.player.credits == 5)
        }
        // Waiting in a fire burns every turn.
        let game = try arena()
        add(32, game.player.tile, to: game)
        let health = game.player.stats.health
        game.act(.wait)
        game.act(.wait)
        precondition(game.player.stats.health == health - 6)
    }

    static func scriptedMovement() throws {
        let game = try arena()
        game.player.tile = 330
        game.world.events[330] = 330 | 2 << 19
        game.world.commands = [
            Instruction(op: 37, argument: 250, mask: 32),
            Instruction(op: 28, argument: 0, mask: 32 | 512)
        ]
        game.act(.forward)
        // The step is already under way when the script pauses, so a later abort does nothing.
        precondition(game.session.delay == 250 && game.player.tile == 331)
        let save = try JSONEncoder().encode(game.session)
        let restored = try Game(resources: resources, saved: JSONDecoder().decode(Session.self, from: save))
        restored.session.delay = 0
        restored.resume()
        precondition(restored.player.tile == 331 && restored.player.moves == 1)

        // Without a pause, the abort keeps the player in place.
        restored.player.tile = 330
        restored.world.commands[0].mask = 0
        restored.world.commands[1] = Instruction(op: 28, argument: 0, mask: 32)
        restored.act(.forward)
        precondition(restored.player.tile == 330 && restored.player.moves == 1)
        restored.player.tile = 331

        // A jump during the departure script replaces the original step.
        restored.world.events[331] = 331 | 1 << 19
        restored.world.commands[0] = Instruction(op: 1, argument: 4 | 12 << 8 | 64 << 16, mask: 32)
        restored.act(.forward)
        precondition(restored.player.tile == 388 && restored.player.direction == 1 && restored.player.moves == 2)
    }

    static func jumps() throws {
        // A jump arrives twice like in the original: fire burns both times, and each arrival takes a turn.
        let game = try arena()
        game.player.tile = 330
        add(32, 388, to: game)
        game.world.events[331] = 331 | 1 << 19
        game.world.commands = [Instruction(op: 1, argument: 4 | 12 << 8, mask: 15)]
        let health = game.player.stats.health
        game.act(.forward)
        precondition(game.player.tile == 388 && game.player.moves == 2 && game.player.stats.health == health - 6)

        // Jumping to the same tile forever is stopped, with or without the display.
        for paced in [false, true] {
            let game = try arena()
            game.paced = paced
            game.player.tile = 330
            game.world.events[331] = 331 | 1 << 19
            game.world.commands = [Instruction(op: 1, argument: 11 | 10 << 8, mask: 15)]
            game.act(.forward)
            for _ in 0..<500 where game.motion.duration > 0 {
                game.motion = Motion()
                game.settle()
            }
            precondition(game.motion.duration == 0 && game.session.ready && game.session.arrival == nil)
            precondition(game.session.message.contains("Event loop interrupted") && game.player.moves == 64)
            // The next action works again.
            game.world.events = [:]
            game.paced = false
            game.act(.forward)
            precondition(game.player.tile == 332)
        }

        // So are maps that lead to each other. The arena has the same event wherever it is entered.
        let loop = try arena()
        for _ in 0..<65 {
            loop.session.exit = Exit(map: "arena.bsp")
            loop.settle()
        }
        precondition(loop.session.exit == nil && loop.session.message.contains("Event loop interrupted"))
    }

    static func motion() throws {
        let game = try arena()
        let half = Motion.stepTime / 2
        var sounds: [Int] = []
        game.play = { sounds.append($0) }
        game.paced = true
        func next() {
            let motion = game.motion
            precondition(motion.cues.allSatisfy { $0.time <= motion.duration })
            game.motion = Motion()
            motion.cues.forEach { $0.run(game) }
            game.settle()
        }

        // An item is picked up when the step ends, and the turn ends after that.
        game.player.tile = 330
        add(31, 331, to: game)
        let item = game.world.things.count - 1
        game.world.things[item].definition = resources.definition(3, 24)!.value
        game.act(.forward)
        precondition(game.motion.camera?.position == Point.center(330) && game.motion.duration == Motion.stepTime)
        precondition(Motion.rest(at: half) == 0.5 && Motion.rest(at: Motion.stepTime) == 0)
        precondition(game.world.things[item].linked && sounds.isEmpty && game.session.message.isEmpty)
        next()
        precondition(!game.world.things[item].linked && sounds == [5060] && game.session.message == "Got Key")
        precondition(game.motion.duration == 0 && game.player.moves == 1)

        // Events that depend on the direction wait for the turn.
        game.world.events[331] = 331 | 1 << 19
        game.world.commands[0] = Instruction(op: 4, argument: 1, mask: 0x10000000)
        game.act(.left)
        precondition(game.motion.camera?.direction == 0 && game.session.message.isEmpty)
        next()
        precondition(game.session.message == "Entry")

        // A secret counts once its door is open, and monsters wait for the door.
        game.world.events[331 - 32] = (331 - 32) | 1 << 10 | 1 << 19
        game.world.commands[1] = Instruction(op: 6, argument: 0, mask: 256)
        game.world.walls[0].flags &= ~4
        let moves = game.player.moves
        sounds = []
        game.act(.use)
        precondition(game.motion.doors == [0: true] && sounds == [5063] && game.player.moves == moves)
        next()
        precondition(sounds == [5063, 5133] && game.session.message.contains("Found Secret!"))
        precondition(game.player.moves == moves + 1)

        // Monsters move after the player, then attack. Views along the way wake nobody.
        game.world.events = [:]
        game.player.tile = 330
        game.player.direction = 0
        let hound = add(21, 333, to: game)
        game.world.things[hound].active = true
        game.act(.forward)
        precondition(game.motion.monsters.isEmpty)
        next()
        let path = game.motion.monsters[hound]!
        precondition(path.count == 2 && path[1] == game.world.things[hound].position)
        let middle = game.motion.position(of: hound, at: half)!
        precondition(middle.square(to: path[0]) == 1024 && middle.square(to: path[1]) == 1024)
        precondition(game.motion.volley == nil && !game.session.message.contains("attacks"))
        game.world.things[hound].active = false
        for time in [half, Motion.stepTime] {
            var renderer = Renderer(game, motion: game.motion, moved: time)
            precondition(renderer.render() != nil)
            precondition(game.world.things[hound].active == (time == Motion.stepTime))
        }
        next()
        precondition(game.motion.volley?.attacker == hound && game.session.message.contains("attacks"))
        next()
        precondition(game.motion.duration == 0)

        // The monsters' turn, and burning, wait until the player's shot has played.
        game.world.things[hound].stats?.health = 255
        game.player.stats.accuracy = 99
        for burning in [false, true] {
            let fire = burning ? add(32, game.player.tile, to: game) : nil
            game.player.stats.health = game.player.stats.maxHealth
            let turn = game.player.moves, health = game.player.stats.health
            game.act(.use)
            precondition(game.fired && game.motion.shot && game.motion.duration == 250 + 350 + 175)
            precondition(game.player.moves == turn && game.player.stats.health == health)
            precondition(!game.session.message.contains("damage!"))
            // The damage shows before the monsters' turn.
            next()
            precondition(game.session.message.contains("damage!") && game.player.moves == turn)
            precondition(!game.session.message.contains("attacks") && game.motion.duration == Renderer.effectTime)
            next()
            precondition(game.player.moves == turn + 1)
            // Monsters don't attack through fire.
            precondition(game.session.message.contains(burning ? "It burns!" : "attacks"))
            if let fire { game.remove(fire) }
            while game.motion.duration > 0 { next() }
        }

        // Skipping ahead resolves everything at once.
        game.act(.right)
        game.act(.right)
        let turns = game.player.moves
        game.player.stats.health = game.player.stats.maxHealth
        game.act(.forward)
        game.finish()
        precondition(game.motion.duration == 0 && game.paced && game.player.moves == turns + 1)
        game.changeMap(Exit(map: "arena.bsp"))
        precondition(game.motion.duration == 0 && game.later.isEmpty && game.attacks.isEmpty)
    }

    static func volleys() throws {
        let game = try arena()
        var sounds: [Int] = []
        game.play = { sounds.append($0) }
        game.paced = true
        func next() {
            let cues = game.motion.cues
            game.motion = Motion()
            cues.forEach { $0.run(game) }
            game.settle()
        }

        // Monsters attack one after another, and each result waits for its attack.
        game.player.tile = 330
        game.player.stats.health = 30
        let hounds = [331, 329, 362].map { add(21, $0, to: game) }
        for hound in hounds {
            game.world.things[hound].active = true
            game.world.things[hound].stats?.accuracy = 255
        }
        game.attacks = hounds.map { Game.Attack(index: $0, target: .player) }
        game.settle()
        for hound in hounds.reversed() {
            let health = game.player.stats.health
            precondition(game.motion.volley?.attacker == hound && game.motion.duration == 1000)
            next()
            precondition(game.player.stats.health < health)
        }
        precondition(game.motion.duration == 0)

        // Every shot of a burst has its own missile, sound and effect. The damage comes at the end.
        for hound in hounds { game.remove(hound) }
        let target = add(20, 333, to: game)
        game.world.things[target].stats?.health = 255
        game.debug.aiOff = true
        game.player.weapon = 6
        game.player.weapons |= 1 << 6
        game.player.ammo[4] = 3
        sounds = []
        game.act(.use)
        let volley = game.motion.volley!
        precondition(volley.shots.map(\.start) == [250, 450, 650] && volley.shots.map(\.launch) == [400, 600, 800])
        // Three tiles at one unit per millisecond.
        precondition(volley.shots.allSatisfy { $0.landing - $0.launch == 192 })
        precondition(volley.missiles(at: 399).isEmpty && volley.missiles(at: 500).first?.x == Point.center(330).x + 100)
        precondition(volley.duration == 992 && game.world.things[target].stats?.health == 255 && sounds.isEmpty)
        var renderer = Renderer(game, motion: game.motion, moved: 500)
        precondition(renderer.render() != nil)
        next()
        precondition(sounds.filter { $0 == 5050 }.count == 3 && !game.effects.isEmpty)
        precondition(game.world.things[target].stats!.health < 255 && game.motion.lingers)
        next()

        // Barrels go off one after another.
        game.world.things[target].linked = false
        let barrels = [100, 101, 102].map { add(31, $0, to: game) }
        game.destroy(.thing(barrels[0]))
        for count in 1...3 {
            precondition(game.world.things.filter { $0.linked && $0.type == 12 }.count == 3 - count)
            precondition(game.motion.duration == Renderer.effectTime)
            next()
        }
        precondition(game.motion.duration == 0)

        // The Cyberdemon's side explosions start a little later.
        game.clearEffects()
        let boss = add(20, 200, to: game)
        game.world.things[boss].definition = Definition(type: 1, subtype: 12, parameter: 256, name: "Cyberdemon")
        game.destroy(.thing(boss))
        precondition(game.effects.map(\.start) == [33, 66, 0])
        precondition(game.effects[1].frame(at: 160) == 0 && game.effects[2].frame(at: 160) == 1)
        precondition(game.effects[2].frame(at: 450) == nil && game.effects[1].frame(at: 450) == 2)
    }

    static func interactions() throws {
        let game = try arena()
        game.world.events[163] = 163 | 1 << 19
        game.world.events[330] = 330 | 1 << 10 | 2 << 19
        game.world.commands = [
            Instruction(op: 3, argument: 10 | 10 << 8, mask: 256),
            Instruction(op: 10, argument: 1 << 8, mask: 256),
            Instruction(op: 21, argument: 2 | 5 << 8, mask: 256 | 512)
        ]
        game.act(.use)
        precondition(game.session.prompt?.password == "Welcome")
        game.respond(cancel: true)
        precondition(game.player.credits == 0 && game.player.moves == 0)
        game.act(.use)
        game.respond("Welcome")
        precondition(game.player.credits == 5 && game.player.moves == 0 && game.session.ready)
        game.act(.use)
        game.respond("Welcome")
        precondition(game.player.credits == 5)

        // Lethal stat changes stop the script and count one death.
        game.world.events[163] = 163 | 2 << 19
        game.world.commands = [
            Instruction(op: 22, argument: 30 << 8, mask: 256),
            Instruction(op: 21, argument: 2 | 5 << 8, mask: 256)
        ]
        game.act(.use)
        game.resume()
        precondition(game.player.stats.health == 0 && game.session.deaths == 1 && game.player.credits == 5)

        let store = try arena()
        store.player.credits = 10
        store.player.ammo[3] = 98
        store.buy(7, price: 5)
        precondition(store.player.ammo[3] == 99 && store.player.credits == 5)
        store.buy(7, price: 5)
        precondition(store.player.credits == 5 && !store.canBuy(7, price: 5))
    }

    static func combat() throws {
        // A captured dog has five times its health and absorbs damage.
        var game = try arena()
        let dog = add(21, game.player.tile - 1, to: game)
        game.player.direction = 2
        game.player.items[4] = 1
        let health = game.world.things[dog].stats!.health
        game.useItem(4)
        precondition(game.player.weapon == 9 && game.player.ammo[5] == min(99, health * 5))
        game.respond()
        let before = game.player.stats.health
        game.pain(3, 0)
        precondition(game.player.stats.health == before && game.player.ammo[5] == min(99, health * 5) - 3)

        // Barrels set each other off, but never hurt the shooter from two tiles away.
        game = try arena()
        game.player.direction = 2
        game.player.tile = 12 * 32 + 10
        let barrels = [8, 7, 6].map { add(31, 12 * 32 + $0, to: game) }
        game.act(.use)
        precondition(barrels.allSatisfy { !game.world.things[$0].linked })
        precondition(game.player.stats.health == game.player.stats.maxHealth)

        // Crates either vanish or turn into something to pick up.
        for _ in 0..<200 {
            game = try arena()
            game.player.direction = 2
            let crate = add(30, game.player.tile - 1, to: game)
            game.act(.use)
            let thing = game.world.things[crate]
            precondition(!thing.linked || thing.type != 12)
        }

        // Long fights keep the state valid.
        for _ in 0..<50 {
            game = try arena()
            for tile in [390, 420, 455, 500] { game.world.things[add(20, tile, to: game)].active = true }
            game.player.tile = 12 * 32 + 2
            for turn in 0..<60 where game.player.stats.health > 0 {
                game.act([.wait, .use, .forward, .left, .backward][turn % 5])
                while game.session.prompt != nil { game.respond() }
                precondition(game.session.valid)
                _ = game.facingName
            }
        }
    }

    static func specialEncounters() throws {
        // A newly visible hound can attack on the turn that exposed it.
        let sight = try arena()
        sight.player.tile = 330
        let hound = add(21, 332, to: sight)
        sight.act(.forward)
        precondition(sight.world.things[hound].active && sight.actorFrame[hound] != nil)

        let game = try arena()
        game.debug.aiOff = true
        game.player.direction = 2
        let enemy = add(20, game.player.tile - 1, to: game)
        // The target is on the adjacent tile but outside the axe's 64-unit reach.
        game.world.things[enemy].x -= 1
        game.player.weapon = 0
        game.player.weapons |= 1
        game.act(.use)
        precondition(!game.world.things[enemy].dead && game.session.message == "Missed!")

        // A miss on an object isn't reported as "No effect!".
        let miss = try arena()
        miss.debug.aiOff = true
        miss.player.tile = 330
        miss.player.direction = 0
        add(31, 332, to: miss)
        // The axe never reaches two tiles.
        miss.player.weapon = 0
        miss.player.weapons |= 1
        miss.act(.use)
        precondition(miss.session.message == "Missed!")

        // A dying revenant explodes and hurts a nearby player.
        let revenant = Definition(type: 1, subtype: 8, parameter: 256, name: "Revenant")
        game.world.things[enemy].definition = revenant
        game.destroy(.thing(enemy))
        precondition(game.player.stats.health < game.player.stats.maxHealth)
        precondition(game.effects.first?.id == 180)
        game.player.stats.health = game.player.stats.maxHealth

        // So does a power coupling.
        let coupling = try arena()
        coupling.debug.aiOff = true
        let target = add(31, coupling.player.tile + 1, to: coupling)
        coupling.world.things[target].definition = Definition(type: 12, subtype: 4, parameter: 0xffff, name: "Coupling")
        coupling.world.couplings[target] = 300
        coupling.destroy(.thing(target))
        precondition(coupling.player.stats.health < coupling.player.stats.maxHealth)

        // A monster from the portal waits a turn, and a captured one still counts as the portal's.
        let portal = try arena()
        portal.player.tile = 464
        portal.player.direction = 3
        portal.world.portal = true
        let first = add(21, 100, to: portal)
        add(21, 102, to: portal)
        portal.act(.wait)
        precondition(portal.world.portalMonster != nil && portal.session.message.contains("Portal spawns"))
        precondition(!portal.session.message.contains("attacks"))
        let captured = portal.world.portalMonster ?? first
        portal.remove(captured)
        portal.world.things[captured].gibbed = true
        portal.world.spawnDelay = 0
        portal.act(.wait)
        precondition(portal.world.portalMonster == captured && portal.world.portal)

        let boss = add(20, 330, to: game)
        game.world.things[boss].definition = Definition(type: 1, subtype: 12, parameter: 256, name: "Cyberdemon")
        let bystander = add(20, 331, to: game)
        game.world.things[bystander].stats?.health = 255
        game.clearEffects()
        game.player.tile = 329
        game.destroy(.thing(boss))
        // Its three explosions hurt other monsters but not the player.
        let center = Point.center(330).x
        precondition(game.effects.filter { $0.id == 180 }.map { $0.x - center } == [16, -16, 0])
        precondition(game.world.things[bystander].stats!.health < 255)
        precondition(game.player.stats.health == game.player.stats.maxHealth)
        let save = try JSONEncoder().encode(game.session)
        let restored = try Game(resources: resources, saved: JSONDecoder().decode(Session.self, from: save))
        restored.pain(100, 0)
        precondition(restored.player.stats.health == restored.player.stats.maxHealth)
        restored.changeMap(Exit(map: "junction.bsp"))
        restored.pain(1, 0)
        precondition(restored.player.stats.health == restored.player.stats.maxHealth - 1)
    }

    static func death() throws {
        let game = try arena()
        game.player.credits = 50
        game.act(.forward)
        game.pain(500, 0)
        precondition(game.player.stats.health == 0 && game.session.deaths == 1 && !game.session.ready)
        game.retry(atJunction: false)
        precondition(game.session.map == "arena.bsp" && game.player.stats.health > 0 && game.player.credits == 0)
        game.pain(500, 0)
        game.retry(atJunction: true)
        precondition(game.session.map == "junction.bsp" && game.session.ready)
    }

    static func endgame() throws {
        let game = try arena()
        // Leaving with a summary records the sector, then shows the epilogue.
        game.trigger(289, 256)
        game.settle()
        precondition(game.session.prompt!.text.contains("Completed!"))
        precondition(game.session.completed == [4] && game.session.cleared == [4])
        game.respond()
        precondition(game.session.scene == .epilogue && !game.session.ready)
        game.finishScene()
        precondition(game.session.map == "junction.bsp" && game.session.ready)
    }

    static func cinema() {
        let game = try! Game(resources: resources)
        let prologue = Cinema(.prologue, game: game)
        // The first tap shows the whole text and the second one turns the page.
        for _ in 0..<4 { prologue.tap() }
        guard case .flight = prologue.page else { preconditionFailure() }
        prologue.update(10001)
        guard case .text = prologue.page else { preconditionFailure() }
        prologue.tap()
        prologue.tap()
        precondition(prologue.page == nil)

        var sounds: [Int] = []
        game.play = { sounds.append($0) }
        let epilogue = Cinema(.epilogue, game: game)
        for _ in 0..<4 { epilogue.tap() }
        guard case .cast(let cast) = epilogue.page else { preconditionFailure() }
        var names: [String] = []
        while case .cast = epilogue.page {
            if !cast.name.isEmpty, names.last != cast.name { names.append(cast.name) }
            if epilogue.time % 1000 < 33 { precondition(cast.frame(epilogue.time) != nil) }
            epilogue.update(33)
        }
        precondition(names == ["Enemy", "Hound"])
        // Each monster arrives, attacks, and dies.
        precondition(sounds.count == 6 && sounds[0] == 5066 && sounds[4] == 5088 && sounds[5] == 5090)
        epilogue.tap()
        precondition(epilogue.page != nil)
        epilogue.update(Cinema.creditsTime)
        epilogue.tap()
        precondition(epilogue.page == nil)

        // Skipping goes from one monster to the next without playing what was skipped.
        let skipped = Cast(resources) { sounds.append($0) }!
        sounds = []
        let second = skipped.next(after: Cast.opening)
        skipped.update(second)
        precondition(skipped.name == "Hound" && sounds == [5066])
        precondition(skipped.next(after: second) == skipped.end - 1500)
    }

    static func particles() throws {
        let game = try arena()
        game.player.direction = 2
        let enemy = add(20, game.player.tile - 1, to: game)
        game.act(.use)
        precondition(game.world.things[enemy].gibbed)
        precondition(game.particles.filter { $0.gib != nil }.count == 5 && game.particles.count > 5)
        precondition(resources.gibs?.pixels[0] == .max && resources.gibs?.pixels[96] != .max)
        // Everything falls out of view in the end.
        precondition(game.particles.contains { $0.position(at: 100) != nil })
        precondition(game.particles.allSatisfy { $0.position(at: 5000) == nil })
        for time in stride(from: 0, to: 2000, by: 100) {
            var renderer = Renderer(game, time: time, elapsed: time, angle: Double(time) / 300)
            precondition(renderer.render() != nil)
        }
        for burst in [Burst.blood, .debris, .dog, .capture, .fire, .door] {
            for distance in 0...5 { game.spray(burst, 0xff, distance: distance) }
        }
        precondition(game.particles.count <= 64)
        game.act(.left)
        precondition(game.particles.isEmpty)
    }

    static func cheats() throws {
        let game = try arena()
        game.debug.noclip = true
        game.act(.forward)
        precondition(game.player.tile == 163)
        game.debug.noclip = false
        game.debug.god = true
        game.pain(500, 0)
        precondition(game.player.stats.health == game.player.stats.maxHealth)
        game.debug.aiOff = true
        let enemy = add(20, 170, to: game)
        game.world.things[enemy].active = true
        game.act(.wait)
        precondition(game.world.things[enemy].position.tile == 170)
        game.giveAll()
        game.giveHealth()
        game.giveLevel()
        precondition(game.player.level == 2 && game.player.experience == 0 && game.player.keys == 15)
        precondition(game.session.prompt?.music == 5043 && game.session.valid)
        game.respond()
        game.debug.onlyRender = true
        let moves = game.player.moves
        game.act(.forward)
        precondition(game.player.tile == 164 && game.player.moves == moves)
        game.warp("junction")
        precondition(game.session.map == "junction.bsp" && game.session.ready)
        game.warp("endgame")
        precondition(game.session.scene == .epilogue)
    }

    static func records() throws {
        let game = try arena()
        game.act(.wait)
        game.session.record.time = 3_725_000
        precondition(game.sectorStats.hasPrefix("Time: 01:02:05|") && game.overallStats.contains("Moves: 1|"))
        game.changeMap(Exit(map: "junction.bsp"))
        precondition(game.session.record.time == 0 && game.player.moves == 0)
        precondition(game.overallStats.hasPrefix("Time: 01:02:05|Moves: 1|"))

        // Active monsters are heard now and then.
        var sounds: [Int] = []
        game.play = { sounds.append($0) }
        game.idle(8000)
        precondition(sounds.isEmpty)
        game.world.things[add(20, 170, to: game)].active = true
        game.idle(1)
        game.idle(5000)
        precondition(sounds == [5078])

        // Saves without a record still load.
        var save = try JSONSerialization.jsonObject(with: JSONEncoder().encode(game.session)) as! [String: Any]
        save["record"] = nil
        let old = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: save))
        precondition(old.record.totalTime == 0)
    }
}
