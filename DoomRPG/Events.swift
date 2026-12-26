import Foundation

extension Game {
    @discardableResult
    func trigger(_ tile: Int, _ flags: Int) -> Bool {
        guard let event = world.events[tile], session.scripts.count < 16,
              flags & 1024 == 0 || event & 0x20000000 == 0 else { return false }
        let start = (event >> 10) & 511
        let state = (event >> 25) & 15
        let count = (event >> 19) & 63
        let key = [8, 4, 1, 2].firstIndex { player.keys & $0 != 0 }
        let mask = flags | (key.map { 0x8000 >> $0 } ?? 0)
        session.scripts.append(Script(tile: tile, mask: mask, state: state,
                                      end: start + count, index: start))
        return runScripts()
    }

    @discardableResult
    func runScripts() -> Bool {
        var handled = false
        var budget = 2048
        while let script = session.scripts.last, session.prompt == nil, session.delay == 0 {
            if script.index == script.end {
                session.scripts.removeLast()
                continue
            }
            guard budget > 0 else {
                session.scripts.removeAll()
                session.message = "Event loop interrupted"
                break
            }
            budget -= 1
            let command = world.commands[script.index]
            session.scripts[session.scripts.count - 1].index += 1
            let mask = command.mask
            let state = script.state == 0 ? 0 : 1 << (15 + script.state)
            guard state == 0 ? mask & 0x1ff0000 == 0 : mask & state != 0,
                  mask & 0xf000 == 0 || mask & 0xf000 == script.mask & 0xf000,
                  mask & script.mask != 0 else { continue }
            let map = session.map
            if execute(command) {
                handled = true
                if map == session.map, mask & 512 != 0 {
                    world.commands[script.index].mask = 0
                }
            }
        }
        return handled
    }

    func respond(_ password: String = "") {
        guard let prompt = session.prompt else { return }
        session.prompt = nil
        if let expected = prompt.password, expected != password {
            session.message = "Incorrect password"
            session.scripts.removeAll()
        } else {
            runScripts()
        }
    }

    func changeMap(_ file: String, position: Int) {
        let name = String(file.split(separator: "/").last ?? "").lowercased()
        guard name.hasSuffix(".bsp") else {
            session.message = "Missing map name"
            return
        }
        do {
            let next = try session.previous[name] ?? resources.level(name)
            session.previous[session.map] = world
            session.completed.insert(session.map)
            session.map = name
            world = next
            session.scripts.removeAll()
            clearEffects()
            spawn(position)
        } catch {
            session.message = error.localizedDescription
        }
    }

    func execute(_ command: Instruction) -> Bool {
        let op = command.op, arg = command.argument
        let tile = (arg & 255) + ((arg >> 8) & 255) * 32
        let value = (arg >> 8) & 255
        let text = world.text(arg)
        switch op {
        case 1:
            guard tile < 1024 else { return false }
            player.tile = tile
            player.direction = ((arg >> 16) + 32) / 64 & 3
            visit()
            trigger(tile, 0x40f | facing)
        case 2:
            changeMap(world.text(arg & 255), position: (arg & 0x7fffffff) >> 8)
        case 3: trigger(tile, 256)
        case 4, 24: session.message = text
        case 5:
            player.stats.hurt(arg, 0)
            hurt = true
        case 6, 12...17:
            guard world.walls.indices.contains(arg) else { return false }
            var line = world.walls[arg]
            if (12...14).contains(op) {
                let lock = op == 12 || (op == 14 && !line.locked)
                line.flags = lock ? line.flags | 1024 : line.flags & ~1024
                if line.texture == 9 || line.texture == 10 { line.texture = lock ? 9 : 10 }
            } else {
                guard !line.locked, !(op == 15 && line.open), !(op == 16 && !line.open) else { return false }
                line.flags ^= 64
                play(line.open ? 5063 : 5064)
            }
            world.walls[arg] = line
        case 7:
            let index = arg & 65535
            guard world.things.indices.contains(index) else { return false }
            world.things[index].info = (world.things[index].info & ~0x11e00) | ((arg >> 16) & 15) << 9
        case 8, 26: session.prompt = Prompt(text: text)
        case 9: world.visited = Set(world.blocks.indices.filter { world.blocks[$0] & 2 == 0 })
        case 10: session.prompt = Prompt(text: world.text(value), password: world.text(arg & 255))
        case 11, 19, 20:
            guard let event = world.events[tile] else { return false }
            let state = (event >> 25) & 15
            let changed = op == 11 ? (arg >> 16) & 15 : max(0, min(9, state + (op == 19 ? 1 : -1)))
            world.events[tile] = (event & ~0x1e000000) | changed << 25
        case 18:
            for index in world.things.indices where world.things[index].tile == tile && world.things[index].stats == nil {
                world.things[index].hidden = true
            }
        case 21...23:
            let stat = arg & 255
            let amounts = [player.stats.health, player.stats.armor, player.credits, player.experience]
            guard amounts.indices.contains(stat) else { return false }
            if op == 23 {
                if amounts[stat] < value {
                    session.prompt = Prompt(text: world.text(arg >> 16))
                    session.scripts.removeAll()
                }
                return true
            }
            let amount = op == 21 ? value : -value
            switch stat {
            case 0: player.stats.health = max(0, min(player.stats.maxHealth, player.stats.health + amount))
            case 1: player.stats.armor = max(0, min(player.stats.maxArmor, player.stats.armor + amount))
            case 2: player.credits = max(0, player.credits + amount)
            default: player.gain(amount)
            }
        case 25: effect((arg >> 16) & 255, tile: tile)
        case 27: session.message = "Game saved"
        case 28: abortMove = true
        case 29: shake = true
        case 30: world.floor = UInt32(arg & 0xffffff)
        case 31: world.ceiling = UInt32(arg & 0xffffff)
        case 32:
            if arg == 0 {
                player.disabled |= player.weapons
                player.weapons = 0
            } else {
                player.weapons |= player.disabled
                player.disabled = 0
                if player.weapons & (1 << player.weapon) == 0 { player.changeWeapon(1) }
            }
        case 33: session.prompt = Prompt(text: "Store", shop: min(3, arg))
        case 34:
            for index in world.things.indices where world.things[index].tile == arg & 1023 && world.things[index].stats == nil {
                world.things[index].info = (world.things[index].info & ~8191) | (arg >> 13 & 511) |
                    ((arg >> 10 & 7) << 9) | 0x80000000
                world.things[index].definition = nil
            }
        case 35:
            particles = UInt32((arg & 255) << 16 | (arg & 0xff00) | ((arg >> 16) & 255))
        case 36: break
        case 37: session.delay = min(30000, arg)
        case 38: world.portal = true
        case 39:
            let first = max(1, arg >> 16)
            if first <= 7 && !(first...7).contains(where: { session.completed.contains(String(format: "level%02d.bsp", $0)) }) {
                session.prompt = Prompt(text: world.text(arg & 65535))
            }
        case 40: player.notes.append(text)
        case 41:
            guard arg < 4, player.keys & (1 << arg) == 0 else { return false }
            session.message = "Need \(["Green", "Yellow", "Blue", "Red"][arg]) Key"
            session.scripts.removeAll()
            play(5065)
        case 42: play(arg & 65535)
        default: return false
        }
        return true
    }

    static let prices = [
        [8, 35, 0, 0, 5, 5, 10, 10, 15, 15, 15, 20, 20],
        [6, 0, 0, 0, 4, 3, 6, 0, 0, 15, 15, 20, 20],
        [6, 25, 50, 0, 3, 4, 8, 6, 12, 15, 15, 20, 20],
        [4, 15, 30, 40, 2, 2, 4, 5, 8, 8, 8, 10, 10]
    ]

    func buy(_ index: Int, price: Int) {
        guard player.credits >= price else { return }
        switch index {
        case 0...3:
            guard player.items[index] < 99 else { return }
            player.items[index] += 1
        case 4...8:
            let ammo = [0, 1, 2, 3, 4][index - 4]
            guard player.ammo[ammo] < 99 else { return }
            player.ammo[ammo] = min(99, player.ammo[ammo] + (ammo == 3 ? 3 : 10))
        case 9: player.stats.accuracy = min(99, player.stats.accuracy + 1)
        case 10: player.stats.agility = min(99, player.stats.agility + 1)
        case 11: player.stats.strength = min(99, player.stats.strength + 1)
        case 12: player.stats.defense = min(99, player.stats.defense + 1)
        default: return
        }
        player.credits -= price
        play(5062)
    }
}
