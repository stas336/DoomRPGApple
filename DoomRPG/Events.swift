import Foundation

extension Game {
    /// Starts the event on a tile. Returns whether any of its commands ran right away.
    @discardableResult
    func trigger(_ tile: Int, _ flags: Int) -> Bool {
        guard let event = world.events[tile], session.scripts.count < 16,
              !flags.has(1024) || !event.has(0x20000000) else { return false }
        let commands = Script.commands(in: event)
        let key = [8, 4, 1, 2].firstIndex { player.keys.has($0) }
        let script = Script(mask: flags | (key.map { 0x8000 >> $0 } ?? 0), state: Script.state(of: event),
                            end: commands.upperBound, index: commands.lowerBound)
        // An open prompt belongs to the script on top.
        if !session.free {
            session.scripts.insert(script, at: 0)
            return false
        }
        session.scripts.append(script)
        return running || runScripts()
    }

    @discardableResult
    private func runScripts() -> Bool {
        running = true
        defer { running = false }
        var handled = false
        var budget = 2048
        while let script = session.scripts.last, session.ready {
            let position = session.scripts.count - 1
            if script.index == script.end {
                session.scripts.removeLast()
                continue
            }
            guard budget > 0 else {
                interrupt()
                break
            }
            budget -= 1
            session.scripts[position].index += 1
            let command = world.commands[script.index]
            guard script.matches(command.mask) else { continue }
            if execute(command, script.mask) {
                handled = true
                if command.mask.has(512) { world.commands[script.index].mask = 0 }
            }
        }
        return handled
    }

    /// Continues after a delay or an answered prompt.
    func resume() {
        jumps = 0
        runScripts()
        settle()
    }

    func respond(_ password: String = "", cancel: Bool = false) {
        guard let prompt = session.prompt, !cancel || prompt.canGoBack else { return }
        session.prompts.removeFirst()
        begin()
        if let expected = prompt.password {
            if !cancel && password == expected {
                say("Correct code!")
            } else {
                if !cancel && !password.isEmpty { say("Invalid code!") }
                stopScript()
            }
        } else if cancel {
            stopScript()
        }
        resume()
    }

    private func stopScript() {
        if !session.scripts.isEmpty { session.scripts.removeLast() }
    }

    // MARK: Changing maps

    func leave(_ exit: Exit) {
        if exit.summary {
            finishSector(exit)
            session.exit = Exit(map: exit.map, position: exit.position)
        } else if exit.map == "endgame.bsp" {
            session.scene = .epilogue
            session.exit = Exit()
        } else {
            changeMap(exit)
        }
    }

    func changeMap(_ exit: Exit) {
        do {
            world = try resources.level(exit.map)
            endRecord()
            session.map = exit.map
            session.stopScripts()
            session.status = ""
            session.arrival = nil
            session.exit = nil
            session.monstersTurn = false
            later = []
            attacks = []
            clearEffects()
            spawn(exit.position)
        } catch {
            say(error.localizedDescription)
        }
    }

    /// Secrets and monsters found so far in this sector.
    var progress: (secrets: (Int, Int), monsters: (Int, Int)) {
        let secrets = walls.filter { $0.flags.has(8) }
        let monsters = things.filter { $0.stats != nil }
        return ((secrets.filter(\.open).count, secrets.count),
                (monsters.filter { $0.dead || $0.gibbed }.count, monsters.count))
    }

    var sectorStats: String {
        let (secrets, monsters) = progress
        return "Time: \(Record.format(session.record.time))|Secrets: \(secrets.0)/\(secrets.1)" +
            "|Monsters: \(monsters.0)/\(monsters.1)|Moves: \(player.moves)|XP Gained: \(player.gained)"
    }

    var overallStats: String {
        func names(_ sectors: Set<Int>) -> String {
            let names = ["Entrance", "Junction"] + (1...7).map { "Sector \($0)" } + ["Junction", "Reactor"]
            let found = sectors.sorted().filter { (1...names.count).contains($0) }.map { names[$0 - 1] }
            return found.isEmpty ? "None" : found.joined(separator: "|")
        }
        let record = session.record
        return "Time: \(Record.format(record.totalTime + record.time))" +
            "|Moves: \(record.totalMoves + player.moves)|Deaths: \(session.deaths)" +
            "||100% Kills|\(names(session.cleared))||100% Secrets|\(names(session.explored))"
    }

    private func finishSector(_ exit: Exit) {
        let (secrets, monsters) = progress
        // The Junction is a hub and does not count.
        if world.id != 2 {
            session.completed.insert(world.id)
            if secrets.0 == secrets.1 { session.explored.insert(world.id) }
            if monsters.0 == monsters.1 { session.cleared.insert(world.id) }
        }
        let overall = exit.map == "endgame.bsp" ? "||Overall|\(overallStats)" : ""
        ask("\(world.name)|Completed!||\(sectorStats)\(overall)", music: 5043)
    }

    // MARK: Commands

    private func execute(_ command: Instruction, _ flags: Int) -> Bool {
        let op = command.op, arg = command.argument
        let low = arg & 255, value = (arg >> 8) & 255
        let tile = low < 32 && value < 32 ? low + value * 32 : nil
        let text = world.text(arg)
        switch op {
        case 1:
            guard let tile else { return false }
            player.tile = tile
            player.direction = Point.direction(arg >> 16 & 255)
            // The view slides in from one tile behind.
            motion.camera = (Point.center(tile) + ahead * -1, player.direction)
            session.arrival = 15
        case 2:
            guard arg != 0 else { break }
            session.exit = Exit(map: mapName(arg), position: (arg & 0x7fffffff) >> 8, summary: arg.has(0x80000000))
        case 3:
            guard let tile else { return false }
            trigger(tile, 256)
        case 4: say(text)
        case 5:
            say("Pain!")
            pain(arg, 0)
        case 6, 15...17: return moveLine(arg, op, flags)
        case 7: return show(arg & 65535, frame: arg >> 16 & 255)
        case 8, 26:
            ask(text, cancellable: op == 8)
            skipTurn = true
        case 9: revealMap()
        case 10:
            ask(world.text(value), password: world.text(low))
            skipTurn = true
        case 11, 19, 20:
            guard let tile, let event = world.events[tile] else { break }
            let state = Script.state(of: event)
            let changed: Int
            switch op {
            case 11: changed = (arg >> 16) & 15
            case 19: changed = state < 9 ? state + 1 : state
            default: changed = max(0, state - 1)
            }
            world.events[tile] = (event & ~0x1e000000) | changed << 25
        case 12...14:
            guard walls.indices.contains(arg) else { return false }
            lock(arg, op == 12 || (op == 14 && !walls[arg].locked))
        case 18:
            guard let tile else { return false }
            for index in thingsAt(tile) { remove(index) }
        case 21, 22: change(low, by: op == 21 ? value : -value)
        case 23:
            let stats = [("health", player.stats.health), ("armor", player.stats.armor),
                         ("funds", player.credits), ("XP", player.experience)]
            guard stats.indices.contains(low), stats[low].1 < value else { break }
            say("Insufficient \(stats[low].0)!")
            stopScript()
            let reason = world.text(arg >> 16)
            if !reason.isEmpty { ask(reason) }
        case 24: session.status = text
        case 25:
            let id = (arg >> 16) & 255
            guard let tile else { return false }
            if id == 1 { explode(tile) } else { effect(id, tile: tile) }
        case 27:
            let x = (arg >> 8) & 31, y = (arg >> 16) & 31, angle = (arg >> 24) & 255
            session.nextRetreat = Exit(map: mapName(arg), position: x | y << 5 | angle << 10)
        case 28: abortMove = true
        case 29: shake = true
        case 30: world.floor = UInt32(arg & 0xffffff)
        case 31: world.ceiling = UInt32(arg & 0xffffff)
        case 32: if arg == 0 { player.removeWeapons() } else { player.restoreWeapons() }
        case 33: ask("Store", shop: Self.prices.indices.contains(arg) ? arg : 0)
        case 34:
            for index in thingsAt(arg & 1023) {
                things[index].info = (things[index].info & ~8191) | (arg >> 13 & 511) |
                    ((arg >> 10 & 7) << 9) | 0x80000000
                things[index].linked = false
            }
        case 35:
            let color = (arg & 255) << 16 | (arg & 0xff00) | ((arg >> 16) & 255)
            let distance = (arg >> 29) & 7
            switch (arg >> 24) & 31 {
            case 0: spray(.blood, color, distance: distance, count: 30)
            case 1: spray(.fire, color, distance: distance)
            case 2: spray(.door, color)
            case 3: spray(.capture, color)
            default: break
            }
        case 36: look()
        case 37: session.delay = arg
        case 38:
            world.portal = true
            world.portalMonster = nil
            world.spawnDelay = Int.random(in: 0...2)
            for index in things.indices
            where world.couplings[index] == nil && things[index].definition?.coupling == true {
                world.couplings[index] = 300
                if world.couplings.count == 2 { break }
            }
        case 39:
            let first = max(1, arg >> 16)
            if first > 11 || !(first...11).contains(where: session.completed.contains) {
                ask(world.text(arg & 65535))
                skipTurn = true
            }
        case 40: player.notes.append(text)
        case 41:
            guard arg < 4, !player.keys.has(1 << arg) else { return false }
            say("Need \(Self.keyNames[arg]) Key")
            stopScript()
            play(5065)
        case 42: play(arg & 65535)
        default: break
        }
        return true
    }

    private func mapName(_ arg: Int) -> String {
        String(world.text(arg & 255).split(separator: "/").last ?? "").lowercased()
    }

    /// Scenery and items on a tile, but no monsters.
    private func thingsAt(_ tile: Int) -> [Int] {
        occupants(tile, Mask.all & ~(1 << Kind.monster)).compactMap { if case .thing(let index) = $0 { return index } else { return nil } }
    }

    private func moveLine(_ index: Int, _ op: Int, _ flags: Int) -> Bool {
        guard walls.indices.contains(index) else { return false }
        let line = walls[index]
        // Using an open door does not close it.
        guard !line.locked, !(op == 15 && line.open), !(op == 16 && !line.open),
              !(op == 6 && flags == 1280 && line.flags & 88 == 64) else { return false }
        walls[index].flags ^= 64
        walls[index].linked = line.open
        play(line.open ? 5064 : 5063)
        motion.doors[index] = !line.open
        afterMotion { game in
            if line.secret {
                game.say("Found Secret!")
                game.gain(5)
                game.play(5133)
            }
            if line.texture == 7 && !line.open { game.play(5068) }
        }
        return true
    }

    private func lock(_ index: Int, _ locked: Bool) {
        let texture = walls[index].texture
        walls[index].flags.set(1024, locked)
        guard texture == (locked ? 10 : 9) else { return }
        walls[index].texture = locked ? 9 : 10
        if let door = resources.definition(Kind.door, locked ? 1 : 2) { walls[index].definition = door.value }
        if !locked { play(5067) }
    }

    private func show(_ index: Int, frame: Int) -> Bool {
        guard things.indices.contains(index) else { return false }
        things[index].info = things[index].info & ~0x11e00 | (frame & 15) << 9
        guard things[index].definition != nil else { return true }
        // Whatever stands in the way is destroyed.
        if let tile = things[index].position.tile {
            for target in occupants(tile, 0x1002).prefix(2) where target != .thing(index) { destroy(target) }
        }
        things[index].linked = true
        return true
    }

    private func change(_ stat: Int, by amount: Int) {
        switch stat {
        case 0:
            let gained = player.stats.heal(amount)
            if gained > 0 { say("Gained \(gained) health") }
            if amount < 0 && !debug.god { hurt = true }
            if !player.alive { died() }
        case 1:
            let gained = player.stats.repair(amount)
            if gained > 0 { say("Gained \(gained) armor") }
        case 2: player.credits = max(0, player.credits + amount)
        case 3: gain(amount)
        default: break
        }
    }

    // MARK: Stores

    struct Product {
        let name: String
        /// What buying it adds to, and how much.
        let supply: WritableKeyPath<Player, Int>
        var amount = 1
    }

    static let itemNames = ["Small medkit", "Large medkit", "Soul Sphere", "Berserker", "Dog collar"]
    static let products = [
        Product(name: itemNames[0], supply: \.items[0]), Product(name: itemNames[1], supply: \.items[1]),
        Product(name: itemNames[2], supply: \.items[2]), Product(name: itemNames[3], supply: \.items[3]),
        Product(name: "10 halon cans", supply: \.ammo[0], amount: 10),
        Product(name: "10 bullets", supply: \.ammo[1], amount: 10),
        Product(name: "10 shells", supply: \.ammo[2], amount: 10),
        Product(name: "3 rockets", supply: \.ammo[3], amount: 3),
        Product(name: "10 cells", supply: \.ammo[4], amount: 10),
        Product(name: "+1 Accuracy", supply: \.stats.accuracy), Product(name: "+1 Agility", supply: \.stats.agility),
        Product(name: "+1 Strength", supply: \.stats.strength), Product(name: "+1 Defense", supply: \.stats.defense)
    ]
    /// The price of every product in each store, or 0 if it isn't sold there.
    static let prices = [
        [8, 35, 0, 0, 5, 5, 10, 10, 15, 15, 15, 20, 20],
        [6, 0, 0, 0, 4, 3, 6, 0, 0, 15, 15, 20, 20],
        [6, 25, 50, 0, 3, 4, 8, 6, 12, 15, 15, 20, 20],
        [4, 15, 30, 40, 2, 2, 4, 5, 8, 8, 8, 10, 10]
    ]

    func canBuy(_ index: Int, price: Int) -> Bool {
        price > 0 && player.credits >= price && player[keyPath: Self.products[index].supply] < 99
    }

    func buy(_ index: Int, price: Int) {
        guard canBuy(index, price: price) else { return }
        player.add(Self.products[index].amount, to: Self.products[index].supply)
        player.credits -= price
        play(5062)
    }
}
