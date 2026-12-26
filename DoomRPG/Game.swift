import Foundation

enum Action {
    case forward, backward, strafeLeft, strafeRight, left, right, use, wait, next, previous
}

struct Prompt: Codable {
    let text: String
    var password: String? = nil
    var shop: Int? = nil
}

struct Script: Codable {
    let tile, mask, state, end: Int
    var index: Int
}

struct Session: Codable {
    var player = Player()
    var map = "intro.bsp"
    var world: Level
    var previous: [String: Level] = [:]
    var scripts: [Script] = []
    var prompt: Prompt?
    var message = ""
    var delay = 0
    var completed = Set<String>()

    var valid: Bool {
        guard (0..<1024).contains(player.tile), (0..<4).contains(player.direction),
              (0..<12).contains(player.weapon), player.ammo.count == 6, player.items.count == 5,
              world.blocks.count == 1024, world.planes.count == 2048,
              scripts.allSatisfy({ $0.index >= 0 && $0.index <= $0.end && $0.end <= world.commands.count }),
              prompt?.shop.map({ Game.prices.indices.contains($0) }) != false else { return false }
        return ([world] + previous.values).allSatisfy { level in
            level.blocks.count == 1024 && level.planes.count == 2048 &&
            level.visited.allSatisfy { (0..<1024).contains($0) } &&
            level.portalMonster.map { level.things.indices.contains($0) } != false &&
            level.things.allSatisfy { thing in
                guard thing.stats != nil else { return true }
                return (0...1).contains(thing.attackIndex) &&
                    thing.definition.map { Stats.monsters.indices.contains($0.subtype) } == true
            }
        }
    }
}

final class Game {
    let resources: Resources
    var session: Session
    var player: Player {
        get { session.player }
        set { session.player = newValue }
    }
    var world: Level {
        get { session.world }
        set { session.world = newValue }
    }
    var play: (Int) -> Void = { _ in }
    var fired = false
    var hurt = false
    var actorFrame: [Int: Int] = [:]
    var effects: [Thing] = []
    var shake = false
    var particles: UInt32?
    var abortMove = false

    init(resources: Resources, saved: Session? = nil) throws {
        self.resources = resources
        if let saved {
            guard saved.valid else { throw DataError.invalid("save file") }
            session = saved
        } else {
            session = Session(world: try resources.level("intro.bsp"))
            spawn(0)
        }
    }

    func spawn(_ position: Int) {
        player.tile = position == 0 ? world.spawn : position & 1023
        player.direction = ((position == 0 ? world.direction : position >> 10) + 32) / 64 & 3
        visit()
        trigger(player.tile, 0x40f | facing)
    }

    var facing: Int { [0x20000000, 0x10000000, 0x80000000, 0x40000000][player.direction] }

    func neighbor(_ tile: Int, _ direction: Int) -> Int? {
        let x = tile % 32 + [1, 0, -1, 0][direction]
        let y = tile / 32 + [0, -1, 0, 1][direction]
        guard (0..<32).contains(x), (0..<32).contains(y) else { return nil }
        return y * 32 + x
    }

    func visit() {
        for y in max(0, player.tile / 32 - 1)...min(31, player.tile / 32 + 1) {
            for x in max(0, player.tile % 32 - 1)...min(31, player.tile % 32 + 1) {
                let tile = y * 32 + x
                if tile == player.tile || world.blocks[tile] & 2 == 0 {
                    world.visited.insert(tile)
                }
            }
        }
    }

    func wall(at tile: Int) -> Int? {
        world.walls.firstIndex {
            $0.tile == tile && ($0.door || resources.definitions[305 + $0.texture] != nil)
        }
    }

    func blocked(_ tile: Int) -> Bool {
        if let index = wall(at: tile) { return !world.walls[index].open }
        return world.blocks[tile] & 1 != 0
    }

    func occupied(_ tile: Int) -> Bool {
        blocked(tile) || world.things.contains { $0.tile == tile && $0.solid }
    }

    func act(_ action: Action) {
        guard session.prompt == nil, session.delay == 0, player.stats.health > 0 else { return }
        session.message = ""
        clearEffects()
        abortMove = false
        let map = session.map
        switch action {
        case .left, .right:
            player.direction = (player.direction + (action == .left ? 1 : 3)) % 4
            trigger(player.tile, facing | 1024)
            return
        case .next, .previous:
            player.changeWeapon(action == .next ? 1 : -1)
            return
        case .forward, .backward, .strafeLeft, .strafeRight:
            let offset = action == .forward ? 0 : action == .backward ? 2 : action == .strafeLeft ? 1 : 3
            let direction = (player.direction + offset) % 4
            guard let target = neighbor(player.tile, direction), !occupied(target) else {
                session.message = "Blocked"
                return
            }
            let entry = [8, 4, 2, 1][direction]
            let origin = player.tile
            trigger(origin, (entry << 4) | 1024)
            guard !abortMove, session.map == map, player.tile == origin, session.prompt == nil else { return }
            player.tile = target
            visit()
            trigger(target, entry | facing | 1024)
            if session.map == map, player.tile == target { collect() }
        case .use:
            guard use() else { return }
        case .wait: break
        }
        if session.map == map, session.prompt == nil, session.delay == 0, player.stats.health > 0 { advance() }
    }

    func collect() {
        for index in world.things.indices {
            let item = world.things[index]
            guard item.tile == player.tile, !item.hidden, !item.dead, let def = item.definition else { continue }
            let id = def.subtype
            let amount = def.parameter
            switch def.type {
            case 3:
                switch id {
                case 20:
                    guard player.stats.health < player.stats.maxHealth else { continue }
                    player.stats.health = min(player.stats.maxHealth, player.stats.health + amount)
                case 21:
                    guard player.stats.armor < player.stats.maxArmor else { continue }
                    player.stats.armor = min(player.stats.maxArmor, player.stats.armor + amount)
                case 22, 23: player.credits += amount
                case 24:
                    guard amount < 4 else { continue }
                    player.keys |= 1 << amount
                default: continue
                }
            case 4:
                guard (25...29).contains(id), player.items[id - 25] < 99 else { continue }
                player.items[id - 25] += 1
            case 5:
                guard id < 9 else { continue }
                if player.weapons & (1 << id) == 0 { player.weapon = id }
                player.weapons |= 1 << id
                let weapon = Weapon.all[id]
                if weapon.cost > 0 { player.ammo[weapon.ammo] = min(99, player.ammo[weapon.ammo] + amount) }
            case 6, 16:
                guard id < 6, player.ammo[id] < 99 else { continue }
                player.ammo[id] = min(99, player.ammo[id] + amount)
            case 10, 11:
                player.stats.hurt(def.type == 10 ? 1 : 10, def.type == 10 ? 2 : 10)
                hurt = true
                session.message = "It burns!"
                continue
            default: continue
            }
            world.things[index].hidden = true
            session.message = "Got \(def.name)"
            play(def.type == 5 ? 5057 : 5062)
        }
    }

    func useItem(_ index: Int) {
        guard player.items[index] > 0, session.prompt == nil, session.delay == 0 else { return }
        clearEffects()
        switch index {
        case 0, 1:
            let amount = resources.definitions.values.first { $0.type == 4 && $0.subtype == index + 25 }?.parameter ?? 10
            player.stats.health = min(player.stats.maxHealth, player.stats.health + amount)
        case 2:
            player.stats.health = player.stats.maxHealth
            player.stats.armor = player.stats.maxArmor
        case 3: player.berserk += 31
        case 4:
            guard let tile = neighbor(player.tile, player.direction),
                  let dog = world.things.firstIndex(where: { $0.tile == tile && $0.solid &&
                      $0.definition?.type == 1 && $0.definition?.subtype == 1 }),
                  let stats = world.things[dog].stats, let definition = world.things[dog].definition else {
                session.message = "No dog within range"
                return
            }
            player.weapons &= ~0xe00
            player.weapon = 9 + min(2, max(0, (definition.parameter - 294) / 173))
            player.weapons |= 1 << player.weapon
            player.ammo[5] = stats.health
            world.things[dog].hidden = true
        default: return
        }
        player.items[index] -= 1
        play(5062)
        advance()
    }

    func use() -> Bool {
        let map = session.map
        var tile = player.tile
        for distance in 1...8 {
            guard let next = neighbor(tile, player.direction) else { break }
            tile = next
            if distance == 1, trigger(tile, 1280) { return false }
            if blocked(tile) {
                if let index = wall(at: tile), let def = resources.definitions[305 + world.walls[index].texture],
                   def.type == 12, def.parameter & (1 << player.weapon) != 0, player.weapons != 0 {
                    guard distance == 1 || player.current.range > 0 else { return false }
                    guard player.ammo[player.current.ammo] >= player.current.cost else {
                        session.message = "Out of ammo"
                        return false
                    }
                    player.ammo[player.current.ammo] -= player.current.cost
                    fired = true
                    play(5044 + player.weapon)
                    world.walls[index].flags |= 64
                    player.gain(1)
                    trigger(tile, 256)
                    return true
                }
                if distance == 1, let index = wall(at: tile), world.walls[index].door {
                    if world.walls[index].locked {
                        session.message = "Locked"
                        return false
                    }
                    world.walls[index].flags |= 64
                    play(5063)
                    return true
                }
                break
            }
            guard let index = world.things.firstIndex(where: {
                $0.tile == tile && ($0.solid || (!$0.hidden && $0.definition?.type == 10))
            }), let def = world.things[index].definition else { continue }
            let weapon = player.current
            guard player.weapons & (1 << player.weapon) != 0,
                  def.type == 1 || (def.type == 10 && player.weapon == 1) ||
                  (def.type == 12 && def.parameter & (1 << player.weapon) != 0) else { break }
            guard distance == 1 || weapon.range > 0 else {
                session.message = "Out of range"
                return false
            }
            guard player.ammo[weapon.ammo] >= weapon.cost else {
                session.message = "Out of ammo"
                return false
            }
            player.ammo[weapon.ammo] -= weapon.cost
            fired = true
            play(5044 + player.weapon)
            if var stats = world.things[index].stats {
                let damage = weapon.attack(from: player.stats, to: &stats, distance: distance,
                                           type: def.subtype, count: weapon.shots, berserk: player.berserk > 0)
                world.things[index].stats = stats
                world.things[index].active = true
                session.message = damage == 0 ? "Miss" : "\(def.name) −\(damage)"
                if stats.health == 0 {
                    kill(index)
                    session.message = "\(def.name) killed · +\(stats.experience) XP"
                    if def.subtype == 12 { trigger(19 * 32 + 18, 256) }
                    if def.subtype == 13 { trigger(31, 256) }
                } else if damage > 0 { actorFrame[index] = 6 }
                if session.map == map, damage > 0, player.weapon == 7 || player.weapon == 8 {
                    blast(at: tile, damage: damage / 2, large: player.weapon == 8)
                }
            } else {
                if def.type == 12 && def.subtype == 4 {
                    let remainder = (world.couplingHealth[index] ?? 300) - weapon.maximum * weapon.shots
                    world.couplingHealth[index] = remainder
                    if remainder > 0 { return true }
                    world.things[index].hidden = true
                    if world.couplingHealth.values.filter({ $0 <= 0 }).count == 2 {
                        world.portal = false
                        for wall in world.walls.indices {
                            let def = resources.definitions[305 + world.walls[wall].texture]
                            if def?.type == 7 && def?.subtype == 3 {
                                world.walls[wall].texture = 92
                                trigger(world.walls[wall].tile, 256)
                                if session.map != map { return true }
                            } else if def?.type == 7 && def?.subtype == 4 {
                                world.walls[wall].texture = 91
                            }
                        }
                    }
                }
                world.things[index].hidden = true
                if def.type == 12 && def.subtype == 1 {
                    blast(at: tile, damage: Int.random(in: 5...28) * 2, large: false)
                } else if def.type == 10 {
                    effect(13, tile: tile)
                }
                player.gain(def.type == 10 ? 2 : 1)
                trigger(tile, 256)
            }
            return true
        }
        session.message = "Nothing to use"
        play(5065)
        return false
    }

    func clearEffects() {
        fired = false
        hurt = false
        actorFrame.removeAll()
        effects.removeAll()
        shake = false
        particles = nil
    }

    func effect(_ id: Int, tile: Int) {
        let sprites = [0, 180, 183, 0, 181, 182, 184, 185, 186, 187, 188, 189, 190, 191]
        guard sprites.indices.contains(id), sprites[id] > 0, (0..<1024).contains(tile) else { return }
        effects.append(Thing(x: tile % 32 * 64 + 32, y: tile / 32 * 64 + 32, info: sprites[id]))
        if id == 1 || id == 4 { shake = true }
        if id == 1 { play(5061) }
        if id == 2 { play(5066) }
    }

    func kill(_ index: Int) {
        let monster = world.things[index]
        guard let stats = monster.stats, let type = monster.definition?.subtype else { return }
        world.things[index].dead = true
        player.gain(stats.experience)
        drop(from: monster, type: type)
    }

    func blast(at tile: Int, damage: Int, large: Bool) {
        effect(large ? 4 : 1, tile: tile)
        func amount(_ target: Int) -> Int {
            let dx = abs(tile % 32 - target % 32)
            let dy = abs(tile / 32 - target / 32)
            let radius = max(dx, dy)
            if radius == 0 || radius > (large ? 2 : 1) { return 0 }
            return radius == 2 || (!large && dx + dy == 2) ? damage / 2 : damage
        }
        let selfDamage = amount(player.tile)
        if selfDamage > 0 {
            player.stats.hurt(selfDamage / 2, selfDamage - selfDamage / 2)
            hurt = true
        }
        for index in world.things.indices where world.things[index].solid && world.things[index].stats != nil {
            let hit = amount(world.things[index].tile)
            guard hit > 0 else { continue }
            world.things[index].stats?.hurt(hit / 2, hit - hit / 2)
            if world.things[index].stats?.health == 0 { kill(index) }
        }
    }

    func drop(from monster: Thing, type: Int) {
        guard ![1, 12, 13].contains(type), Int.random(in: 0...255) >= 51 else { return }
        let roll = Int.random(in: 0...255)
        let item: (Int, Int)
        if Bool.random() {
            item = (3, roll < 115 ? 20 : roll < 230 ? 21 : 22)
        } else {
            switch type {
            case 0, 2: item = (6, type == 0 && roll < 32 ? 2 : 1)
            case 6: item = (4, roll < 15 ? 26 : 25)
            case 7, 10: item = (3, 23)
            case 8: item = (6, 3)
            case 9: item = (6, 4)
            case 11: item = (16, roll < 32 ? 4 : 2)
            default: return
            }
        }
        guard let entry = resources.definitions.first(where: {
            $0.value.type == item.0 && $0.value.subtype == item.1
        }) else { return }
        world.things.append(Thing(x: monster.x, y: monster.y, info: entry.key, definition: entry.value))
    }

    func spawnMonster() {
        if let index = world.portalMonster, !world.things[index].dead { return }
        if world.spawnDelay > 0 {
            world.spawnDelay -= 1
            return
        }
        let candidates = world.things.indices.filter {
            let thing = world.things[$0]
            return thing.stats != nil && thing.solid && !thing.active
        }
        guard let index = candidates.randomElement() else {
            world.portal = false
            return
        }
        guard let tile = [496, 495, 497].first(where: { $0 != player.tile && !occupied($0) }) else { return }
        world.things[index].x = tile % 32 * 64 + 32
        world.things[index].y = tile / 32 * 64 + 32
        world.things[index].active = true
        effect(2, tile: tile)
        world.portalMonster = index
        world.spawnDelay = Int.random(in: 1...4)
        session.message = "Portal spawns \(world.things[index].definition?.name ?? "")!"
    }

    func advance() {
        player.turns += 1
        player.berserk = max(0, player.berserk - 1)
        if world.portal { spawnMonster() }
        let origin = player.tile
        guard world.things.contains(where: { $0.stats != nil && $0.solid }) else { return }
        let barriers = Set(world.walls.compactMap { line in
            (line.door || resources.definitions[305 + line.texture] != nil) && !line.open ? line.tile : nil
        })
        let passable = Set(world.walls.filter(\.open).map(\.tile))
        var distance = [Int](repeating: -1, count: 1024)
        distance[origin] = 0
        var queue = [origin]
        var cursor = 0
        while cursor < queue.count {
            let tile = queue[cursor]
            cursor += 1
            guard distance[tile] < 8 else { continue }
            for direction in 0..<4 {
                guard let next = neighbor(tile, direction), distance[next] < 0, !barriers.contains(next),
                      world.blocks[next] & 1 == 0 || passable.contains(next) else { continue }
                distance[next] = distance[tile] + 1
                queue.append(next)
            }
        }
        for index in world.things.indices {
            let monster = world.things[index]
            guard monster.solid, let stats = monster.stats, let type = monster.definition?.subtype,
                  distance.indices.contains(monster.tile), distance[monster.tile] > 0 else { continue }
            let steps = distance[monster.tile]
            let aligned = origin % 32 == monster.tile % 32 || origin / 32 == monster.tile / 32
            let direct = abs(origin % 32 - monster.tile % 32) + abs(origin / 32 - monster.tile / 32)
            let sight = aligned && steps == direct
            guard monster.active || sight else { continue }
            world.things[index].active = true
            let weapon = Weapon.all[Weapon.attacks[2 * type + monster.attackIndex]]
            if sight && steps <= 1 + weapon.range {
                let before = player.stats
                let damage = weapon.attack(from: stats, to: &player.stats, distance: steps,
                                           type: -1, count: Weapon.bursts[type])
                actorFrame[index] = 1
                if damage > 0 {
                    if player.weapon >= 9 && player.ammo[5] > 0 {
                        player.stats = before
                        player.ammo[5] = max(0, player.ammo[5] - damage)
                        if player.ammo[5] == 0 {
                            player.weapons &= ~0xe00
                            player.changeWeapon(1)
                        }
                    }
                    play(5055)
                    hurt = true
                    session.message = "\(monster.definition?.name ?? "") hits for \(damage)"
                }
                if player.stats.health == 0 { return }
            } else {
                for direction in 0..<4 {
                    guard let next = neighbor(monster.tile, direction), next != origin,
                          distance[next] == steps - 1, !occupied(next) else { continue }
                    world.things[index].x = next % 32 * 64 + 32
                    world.things[index].y = next / 32 * 64 + 32
                    break
                }
            }
        }
    }
}
