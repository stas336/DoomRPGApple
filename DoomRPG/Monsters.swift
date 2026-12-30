import Foundation

/// Everything that sets a kind of monster apart. Each kind comes in three strengths.
struct Species {
    let stats: Stats
    /// The two weapons a monster picks from.
    let weapons: [Int]
    /// Shots per attack.
    var burst = 1
    // The numbers of its sounds. Of several, a random one plays.
    let idle: Int?
    let sight, attack: [Int], pain: Int, death: [Int]
    /// Obstacles that don't stop it, one bit per type.
    var immunity = 0
    /// How long one shot of its attack takes, in milliseconds.
    var pace = 500

    static let zombie = 0, hound = 1, commando = 2, imp = 3, lostSoul = 4, pinky = 5, cacodemon = 6
    static let painElemental = 7, revenant = 8, mancubus = 9, archvile = 10, baron = 11
    static let cyberdemon = 12, kronos = 13

    private static let fire = 1 << Kind.fire, lava = 1 << Kind.lava

    static let all = [
        Species(stats: Stats(5, 4, 13, 13, 13, 13), weapons: [2, 3], idle: 5078,
                sight: [5079, 5080, 5106], attack: [5046, 5047], pain: 5085, death: [5082, 5084, 5107]),
        Species(stats: Stats(7, 3, 12, 14, 12, 12), weapons: [12, 13], idle: 5086,
                sight: [5087], attack: [5088, 5088], pain: 5089, death: [5090]),
        Species(stats: Stats(10, 5, 14, 7, 13, 12), weapons: [4, 4], burst: 3, idle: 5078,
                sight: [5079, 5080, 5106], attack: [5046, 5046], pain: 5085, death: [5082, 5084, 5107], pace: 200),
        Species(stats: Stats(9, 4, 13, 14, 13, 13), weapons: [15, 12], idle: 5069,
                sight: [5070, 5071], attack: [5072, 5096], pain: 5085, death: [5076, 5077]),
        Species(stats: Stats(6, 3, 14, 6, 15, 15), weapons: [13, 14], burst: 3, idle: 5108,
                sight: [], attack: [5100, 5100], pain: 5099, death: [5101], immunity: fire | lava, pace: 250),
        Species(stats: Stats(10, 5, 14, 16, 12, 13), weapons: [13, 12], idle: 5108,
                sight: [5093], attack: [5094, 5094], pain: 5099, death: [5095]),
        Species(stats: Stats(13, 7, 12, 10, 13, 15), weapons: [15, 13], burst: 3, idle: 5108,
                sight: [5097], attack: [5072, 5096], pain: 5099, death: [5102], immunity: lava, pace: 250),
        Species(stats: Stats(15, 8, 14, 12, 12, 12), weapons: [15, 14], idle: 5108,
                sight: [5109], attack: [5072, 5096], pain: 5110, death: [5111], immunity: lava, pace: 300),
        Species(stats: Stats(13, 8, 16, 14, 15, 15), weapons: [7, 12], idle: 5104,
                sight: [5103], attack: [5105, 5112], pain: 5085, death: [5113]),
        Species(stats: Stats(20, 10, 16, 14, 15, 15), weapons: [7, 3], idle: 5078,
                sight: [5115], attack: [5116, 5047], pain: 5117, death: [5118]),
        Species(stats: Stats(18, 9, 15, 17, 14, 16), weapons: [15, 15], idle: 5119,
                sight: [5120], attack: [5121, 5121], pain: 5122, death: [5123], immunity: fire),
        Species(stats: Stats(25, 15, 16, 15, 15, 15), weapons: [16, 17], idle: 5108,
                sight: [5125], attack: [5072, 5072], pain: 5099, death: [5126]),
        Species(stats: Stats(255, 255, 45, 30, 35, 40), weapons: [7, 17], idle: 5108,
                sight: [5128], attack: [5051, 5130], pain: 5099, death: [5129]),
        Species(stats: Stats(255, 250, 30, 35, 40, 55), weapons: [12, 13], burst: 3, idle: nil,
                sight: [5097], attack: [5096, 5096], pain: 5137, death: [5138], immunity: fire | lava, pace: 250)
    ]
}

extension Game {
    struct Attack {
        let index: Int
        let target: Target
        var raises = false
    }

    /// Starts the monsters' turn: everyone moves first, then the attacks land in reverse order.
    func advance() {
        player.moves += 1
        if player.berserk > 0 {
            player.berserk -= 1
            if player.berserk == 0 { say("Berserker expired!") }
        }
        if debug.aiOff { return }
        if things.contains(where: \.asleep) { look() }
        // The new monster waits until the next turn.
        if world.portal { spawnMonster() }
        attacks = things.indices.compactMap { index in
            things[index].awake ? think(index) : nil
        }
    }


    private func think(_ index: Int) -> Attack? {
        let monster = things[index]
        guard let type = monster.breed else { return nil }
        let goal = here
        let square = monster.position.square(to: goal)
        let aligned = monster.x == goal.x || monster.y == goal.y

        if type == Species.archvile {
            if roll() < 84, let corpse = things.firstIndex(where: {
                $0.dead && !$0.gibbed && free($0.position, Mask.place) &&
                    (1...0x4000).contains($0.position.square(to: monster.position))
            }) {
                return Attack(index: index, target: .thing(corpse), raises: true)
            }
            things[index].attackIndex ^= 1
        }

        let range = things[index].weapon.range
        var target: Target?
        if aligned && square <= (1 + range) * (1 + range) * 4096 {
            let hit = trace(monster.position, goal, Mask.attack, ignoring: index).first
            if hit == nil { target = .player } else if let hit, self.type(hit) == Kind.breakable { target = hit }
        }
        let attack = target.map { Attack(index: index, target: $0) }
        let reach = (1 + range) / 2
        if attack != nil && (reach == 0 || roll() < 217) { return attack }

        // Head for the tile in front of the player, but sometimes back off when too close.
        var aim = goal + ahead
        if aligned && square <= reach * reach * 4096 && roll() < 38 {
            aim.x -= (goal.x - monster.x).signum() * 64
            aim.y -= (goal.y - monster.y).signum() * 64
        }
        return step(index, toward: aim) ? charge(index, type) : attack
    }

    /// Fast monsters keep moving, and some types attack at the end of their move.
    private func charge(_ index: Int, _ type: Int) -> Attack? {
        let goal = here
        func adjacent() -> Bool { things[index].position.square(to: goal) <= 4096 }
        if type == Species.lostSoul || type == Species.kronos {
            for _ in 0..<2 where !adjacent() {
                guard step(index, toward: goal) else { return nil }
            }
        }
        guard [Species.hound, Species.lostSoul, Species.pinky, Species.kronos].contains(type), adjacent(),
              trace(things[index].position, goal, Mask.attack, ignoring: index).isEmpty else { return nil }
        return Attack(index: index, target: .player)
    }

    private func step(_ index: Int, toward goal: Point) -> Bool {
        let start = things[index].position
        let mask = Mask.monster & ~(things[index].species?.immunity ?? 0)

        func clear(_ from: Point, _ to: Point) -> Bool {
            let hits = trace(from, to, mask, ignoring: index)
            guard hits.count == 1, case .wall(let line) = hits[0], type(hits[0]) == Kind.door else { return hits.isEmpty }
            let door = walls[line]
            return from.x == door.x1 || from.x == door.x2 || from.y == door.y1 || from.y == door.y2
        }
        // Looks two greedy steps ahead, working on tile corners like the original.
        func cost(_ start: Point) -> Int {
            var spot = start * 64
            let end = Point(x: goal.x >> 6, y: goal.y >> 6) * 64
            if spot == end { return 0 }
            for step in 0..<2 {
                let options = [0, 2, 3, 1].map { spot.neighbors[$0] }.filter { clear(spot, $0) }
                spot = options.min { $0.square(to: end) < $1.square(to: end) } ?? spot
                if spot == end { return step }
            }
            return 2 + spot.square(to: end) / 4096
        }

        let options = start.neighbors.filter { clear(start, $0) }
            .map { (spot: $0, cost: cost(Point(x: $0.x >> 6, y: $0.y >> 6))) }
        let best = options.map(\.cost).min()
        guard let choice = options.filter({ $0.cost == best }).randomElement() else { return false }
        motion.monsters[index, default: [start]].append(choice.spot)
        things[index].position = choice.spot
        if things[index].breed == Species.cyberdemon { play(5127) }
        return true
    }

    func perform(_ attack: Attack) {
        let monster = things[attack.index], weapon = monster.weapon, target = attack.target
        guard player.alive, monster.linked, let stats = monster.stats, let species = monster.species else { return }
        let frame = attack.raises || monster.attackIndex == 1 ? 5 : 1
        actorFrame[attack.index] = frame
        if attack.raises {
            say("\(monster.name) casts raise")
            return play([Hit()], by: attack.index, frame: frame, sound: 5124, pose: species.pace, missile: nil,
                        from: monster.position, to: monster.position) { _, _ in } result: { $0.raise(target) }
        }
        say("\(monster.name) attacks")
        let hits = target != .player ? [Hit(damage: 1, landed: true)]
            : weapon.attack(from: stats, to: player.stats, square: 0, type: -1, shots: species.burst)
        var missile = weapon.missile, gap = 48
        switch monster.breed {
        case Species.archvile:
            missile = Missile(impact: 9, glows: true)
            gap = 30
        case Species.revenant where missile?.sprite == nil: missile?.impact = 12
        default: if missile?.sprite == 201 { missile?.sprite = 203 }
        }
        // Hits land just in front of the target.
        let goal = target == .player ? here : entity(target)?.position ?? here
        let way = Point(x: (monster.x - goal.x).signum(), y: (monster.y - goal.y).signum())
        play(hits, by: attack.index, frame: frame, sound: species.attack[monster.attackIndex], pose: species.pace,
             missile: missile, from: monster.position, to: goal + way * gap) { game, _ in
            if target == .player { game.flinch() }
        } result: { game in
            guard target == .player else { return game.destroy(target) }
            if hits.total.total == 0 { game.say("Dodged!") } else { game.pain(hits.total, felt: true) }
        }
    }

    private func raise(_ target: Target) {
        guard case .thing(let index) = target, things[index].dead,
              free(things[index].position, Mask.place) else { return say("Raise failed!") }
        things[index].stats?.restore()
        things[index].dead = false
        things[index].linked = true
        things[index].active = true
        say("\(things[index].name) is revived!")
    }

    private func spawnMonster() {
        if let index = world.portalMonster, !things[index].dead { return }
        if world.spawnDelay > 0 {
            world.spawnDelay -= 1
            return
        }
        let candidates = things.indices.filter { things[$0].asleep }
        guard let index = candidates.randomElement() else {
            world.portal = false
            return
        }
        world.spawnDelay = Int.random(in: 1...4)
        guard let tile = [496, 495, 497].first(where: { occupants($0, Mask.monster).isEmpty }) else { return }
        things[index].position = .center(tile)
        world.portalMonster = index
        effect(2, tile: tile)
        say("Portal spawns \(things[index].name)!")
    }
}
