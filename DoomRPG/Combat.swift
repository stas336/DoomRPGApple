import Foundation

/// A random byte, which most of the original's chances are based on.
func roll() -> Int { Int.random(in: 0...255) }

struct Stats: Codable {
    var health, armor, defense, strength, agility, accuracy: Int
    var maxHealth, maxArmor: Int

    init(_ health: Int, _ armor: Int, _ defense: Int, _ strength: Int, _ agility: Int, _ accuracy: Int) {
        self.health = health
        self.armor = armor
        self.defense = defense
        self.strength = strength
        self.agility = agility
        self.accuracy = accuracy
        maxHealth = health
        maxArmor = armor
    }

    static func monster(_ definition: Definition) -> Stats? {
        guard definition.type == Kind.monster, Species.all.indices.contains(definition.subtype) else { return nil }
        let base = Species.all[definition.subtype].stats
        let scale = max(1, definition.parameter)
        let variation = scale / 4
        func factor() -> Int { scale - variation + variation * 2 * roll() / 256 }
        func scaled(_ value: Int, _ factor: Int) -> Int { min(255, max(1, value * factor / 256)) }
        let protection = factor()
        return Stats(scaled(base.health, factor()), scaled(base.armor, protection),
                     scaled(base.defense, protection), scaled(base.strength, factor()),
                     scaled(base.agility, factor()), scaled(base.accuracy, factor()))
    }

    var experience: Int {
        ((defense + strength) * 5 + (agility + accuracy) * 3 + (maxHealth + maxArmor) * 5 + 49) / 50
    }

    /// Remaining health at which a body is torn apart.
    var gibLimit: Int { -(maxHealth * 256 / 637) }

    /// Changes a value within its limits and returns the difference.
    private mutating func change(_ stat: WritableKeyPath<Stats, Int>, by amount: Int, limit: Int) -> Int {
        let before = self[keyPath: stat]
        self[keyPath: stat] = max(0, min(limit, before + amount))
        return self[keyPath: stat] - before
    }

    @discardableResult
    mutating func heal(_ amount: Int) -> Int { change(\.health, by: amount, limit: maxHealth) }
    @discardableResult
    mutating func repair(_ amount: Int) -> Int { change(\.armor, by: amount, limit: maxArmor) }

    mutating func restore() {
        health = maxHealth
        armor = maxArmor
    }

    mutating func hurt(_ hit: Hit) {
        let absorbed = min(armor, hit.armorDamage)
        armor -= absorbed
        health = max(0, health - hit.total + absorbed)
    }
}

/// What a weapon throws at its target.
struct Missile {
    /// Claws and spells have no sprite and land at once.
    var sprite: Int?
    /// The effect where it lands.
    var impact: Int
    /// Map units every 16 milliseconds.
    var speed = 16
    var glows = false
}

struct Weapon {
    let name: String
    let minimum, maximum, range, accuracy, ammo, cost, armorDamage: Int
    let shots: Int
    /// How long firing one shot takes, in milliseconds.
    let pose: Int
    var missile: Missile?

    init(_ name: String, _ minimum: Int, _ maximum: Int, _ range: Int, _ accuracy: Int,
         _ ammo: Int, _ cost: Int, _ armorDamage: Int, shots: Int = 1,
         pose: Int = 400, missile: Missile? = nil) {
        self.name = name
        self.minimum = minimum
        self.maximum = maximum
        self.range = range
        self.accuracy = accuracy
        self.ammo = ammo
        self.cost = cost
        self.armorDamage = armorDamage
        self.shots = shots
        self.pose = pose
        self.missile = missile
    }

    // The weapons with rules of their own, and the first of the three dogs.
    static let axe = 0, extinguisher = 1, launcher = 7, bfg = 8, dog = 9

    static let all = [
        Weapon("Axe", 3, 12, 0, 70, 0, 0, 25, pose: 300),
        Weapon("Fire Extinguisher", 1, 2, 0, 100, 0, 1, 204, pose: 500),
        Weapon("Pistol", 6, 7, 5, 80, 1, 1, 102, pose: 350),
        Weapon("Shotgun", 6, 10, 2, 80, 2, 1, 128, pose: 350),
        Weapon("Chaingun", 3, 6, 3, 90, 1, 3, 102, shots: 3, pose: 150),
        Weapon("Super Shotgun", 12, 18, 1, 90, 2, 2, 51),
        Weapon("Plasma Gun", 6, 8, 4, 90, 4, 3, 230, shots: 3, pose: 100,
               missile: Missile(sprite: 200, impact: 5, glows: true)),
        Weapon("Rocket Launcher", 15, 36, 8, 70, 3, 1, 128, pose: 500,
               missile: Missile(sprite: 201, impact: 1, speed: 8)),
        Weapon("BFG", 60, 105, 8, 100, 4, 15, 76, pose: 500, missile: Missile(sprite: 202, impact: 4, speed: 4, glows: true)),
        Weapon("Hell Hound", 5, 9, 0, 75, 5, 0, 25),
        Weapon("Cerberus", 8, 12, 0, 75, 5, 0, 25),
        Weapon("Demon Wolf", 15, 18, 0, 75, 5, 0, 25),
        Weapon("Melee", 3, 5, 0, 90, 0, 0, 128, missile: Missile(impact: 10)),
        Weapon("Melee", 4, 7, 0, 80, 0, 0, 128, missile: Missile(impact: 11)),
        Weapon("Melee", 5, 15, 0, 70, 0, 0, 128, missile: Missile(impact: 12)),
        Weapon("Missile", 4, 10, 3, 85, 0, 0, 128, missile: Missile(sprite: 204, impact: 6, glows: true)),
        Weapon("Boss missile", 10, 20, 3, 75, 0, 0, 128, missile: Missile(sprite: 205, impact: 7)),
        Weapon("Rocket", 15, 30, 2, 80, 0, 0, 128, missile: Missile(sprite: 206, impact: 8, glows: true))
    ]

    func multiplier(_ type: Int) -> Int {
        let category = cost == 0 && ammo == 0 ? -1 : ammo
        switch (type, category) {
        case (0, -1), (6, -1), (8, -1): return 768
        case (0, _), (2, -1): return 204
        case (1, 2): return 409
        case (2, 4), (3, 2), (9, 3), (11, 2): return 512
        case (3, 4), (7, 1), (9, 5), (10, 1): return 165
        case (4, -1), (5, 3): return 191
        case (4, 0): return 2550
        case (5, 2), (12, 3), (13, 4): return 382
        case (6, 5), (8, 2): return 140
        case (7, 5): return 637
        case (10, 0): return 1530
        default: return 256
        }
    }

    /// Rolls every shot of an attack. The target only takes damage when the caller applies the result.
    func attack(from source: Stats, to target: Stats, square: Int, type: Int,
                shots: Int, berserk: Bool = false) -> [Hit] {
        let excess = square - (range * range + 1) * 4096
        if range == 0 && excess > 0 { return Array(repeating: Hit(), count: shots) }
        // The original skips the two-tile step (4).
        let penalties = [1, 9, 16, 25, 36, 49, 64].prefix { $0 * 4096 < excess }.count
        let accuracy = source.accuracy * 128 / max(1, target.agility) + accuracy * 256 / 200
        let chance = ammo == 2 ? accuracy : accuracy - penalties * (accuracy * 76 / 256)
        var critical = false
        return (0..<shots).map { shot in
            let value = roll()
            guard value < chance else { return Hit() }
            // A critical first shot carries over to the rest of the burst.
            if shot == 0 { critical = value < chance / 20 }
            let strength = minimum * 256 + roll() * (maximum - minimum)
            var damage = strength * (source.strength * 256 / max(1, target.defense)) / 256
            damage *= (critical ? 2 : 1) * (berserk ? 3 : 1)
            damage = damage * multiplier(type) / 256
            damage = max(256, min(255744, damage - penalties * (damage * 76 / 256)))
            let armor = damage * armorDamage / 256
            return Hit(damage: (damage - armor + 128) / 256, armorDamage: (armor + 128) / 256,
                       critical: critical, landed: true)
        }
    }
}

extension [Hit] {
    /// The whole burst as one hit.
    var total: Hit {
        Hit(damage: map(\.damage).reduce(0, +), armorDamage: map(\.armorDamage).reduce(0, +),
            critical: first?.critical == true, landed: last?.landed == true)
    }
}

struct Hit {
    var damage = 0, armorDamage = 0
    var critical = false
    /// For a burst, whether its last shot hit.
    var landed = false
    var total: Int { damage + armorDamage }

    func scaled(_ part: Int, _ whole: Int) -> Hit {
        Hit(damage: damage * part / whole, armorDamage: armorDamage * part / whole)
    }
}

extension Game {
    func fire(at goal: Target) -> Bool {
        guard player.has(player.weapon), let target = entity(goal), let object = target.definition else { return false }
        let weapon = player.current
        guard player.ammo[weapon.ammo] >= weapon.cost else {
            session.message = "Not enough ammo!"
            return false
        }
        player.ammo[weapon.ammo] -= weapon.cost
        fired = true
        if weapon.cost > 0 {
            let shotsLeft = player.ammo[weapon.ammo] / weapon.cost
            switch shotsLeft {
            case 0: say("Last shot!")
            case 1: say("1 shot left!")
            case 2, 3: say("\(shotsLeft) shots left!")
            default: break
            }
        }
        let square = here.square(to: target.position)
        let distance = [4096, 16384, 36864, 65536].prefix { $0 < square }.count + 1
        let defense = object.subtype == Breakable.coupling ? 25 : player.stats.strength * 176 / 256
        let stats = target.stats ?? Stats(1, 0, defense, 1, player.stats.accuracy * 204 / 256, 1)
        var hits = weapon.attack(from: player.stats, to: stats, square: square,
                                 type: target.stats == nil ? -1 : object.subtype,
                                 shots: weapon.shots, berserk: player.berserk > 0)
        var victim: Int?
        if case .thing(let index) = goal, target.stats != nil { victim = index }
        var missile = weapon.missile
        let escaped = object.subtype == Species.kronos && hits[0].landed && victim.map(teleport) == true
        if escaped {
            // Only the first shot misses, but nothing is seen of the others.
            hits[0] = Hit()
            missile = nil
        }
        if victim == nil && !suits(goal, object) { hits = hits.map { _ in Hit() } }
        let total = hits.total

        play(hits, sound: player.weapon == Weapon.axe && object.type == Kind.monster ? 5136 : 5044 + player.weapon,
             pose: weapon.pose, missile: missile, from: here, to: target.position) { game, hit in
            if escaped { return }
            if let victim { game.bleed(victim, hit, distance: distance) } else { game.scatter(object, distance) }
        } result: { game in
            guard victim == nil ? total.landed : total.total > 0 else {
                if !escaped { game.sayMissed() }
                return
            }
            if let victim {
                game.say("\(total.critical ? "Crit! " : "")\(total.total) damage!")
                game.wound(victim, total, torn: !escaped && hits.contains { game.tears(victim, $0, distance: distance) })
            } else {
                game.damage(goal, object, total)
            }
            if case .thing = goal, total.landed, [Weapon.launcher, Weapon.bfg].contains(game.player.weapon) {
                game.splash(game.tile(goal), total.scaled(1, 2), large: game.player.weapon == Weapon.bfg, own: true)
            }
        }
        return true
    }

    /// Plays an attack shot by shot, then applies its result.
    func play(_ hits: [Hit], by attacker: Int? = nil, frame: Int = 0, sound: Int, pose: Int, missile: Missile?,
              from: Point, to target: Point, impact: @escaping (Game, Hit) -> Void,
              result: @escaping (Game) -> Void) {
        var volley = Volley(attacker: attacker, frame: frame, pose: pose, missile: missile)
        var cues: [(time: Int, run: (Game) -> Void)] = []
        var start = 250
        var struck = false
        for (index, hit) in hits.enumerated() {
            struck = struck || hit.landed
            let struck = struck
            var spot = target
            var flight = 0
            if let missile, missile.sprite != nil {
                let way = Point(x: target.x - from.x, y: target.y - from.y)
                // A miss passes on either side.
                let side = hit.landed ? 0 : (player.moves + index) % 2 == 0 ? 25 : -25
                spot = target + Point(x: way.y.signum(), y: way.x.signum()) * side
                flight = max(abs(way.x), abs(way.y)) * 16 / missile.speed
            }
            let launch = start + 150, landing = launch + flight
            volley.shots.append(.init(start: start, launch: launch, landing: landing, from: from, to: spot))
            cues.append((launch, { $0.play(sound) }))
            cues.append((landing, { [spot] game in
                if struck, let missile { game.effect(missile.impact, at: spot, glows: missile.glows) }
                if hit.landed { impact(game, hit) }
            }))
            start += max(150, pose) + pose / 2
            volley.duration = max(volley.duration, start, landing)
        }
        if paced {
            motion.volley = volley
            motion.cues = cues.sorted { $0.time < $1.time }
        } else {
            cues.forEach { $0.run(self) }
        }
        afterMotion(result)
    }

    /// Leaves time to see something before the turn goes on.
    func pause(_ time: Int = Renderer.effectTime) {
        if paced { motion.pause = max(motion.pause, time) }
    }

    private func sayMissed() { say(player.weapon == Weapon.extinguisher ? "No effect!" : "Missed!") }

    /// Whether the player's weapon works on an object.
    private func suits(_ target: Target, _ object: Definition) -> Bool {
        let suitable = object.type == Kind.fire ||
            (object.subtype == Breakable.door ? player.weapon == Weapon.axe : player.weapon != Weapon.extinguisher)
        return suitable && vulnerable(target)
    }

    private func scatter(_ object: Definition, _ distance: Int) {
        switch (object.type, object.subtype) {
        case (Kind.fire, _): spray(.fire, 0xcccc00, distance: distance)
        case (Kind.breakable, Breakable.door): spray(.door, 0xbbbbbb)
        case (Kind.breakable, Breakable.crate), (Kind.breakable, Breakable.coupling):
            spray(.debris, 0xbbbbbb, distance: distance)
        default: break
        }
    }

    private func damage(_ target: Target, _ object: Definition, _ hit: Hit) {
        if case .thing(let index) = target, let health = world.couplings[index] {
            world.couplings[index] = health - hit.total
            if health > hit.total { return say("Hit \(object.name) for \(hit.total) damage!") }
            say("\(object.name) destroyed!")
        }
        destroy(target)
    }

    private func vulnerable(_ target: Target) -> Bool {
        if definition(target)?.coupling == true {
            guard case .thing(let index) = target else { return false }
            return world.couplings[index] != nil
        }
        return [Kind.monster, Kind.fire, Kind.breakable].contains(type(target))
    }

    /// Kronos escapes the first hit and some of the later ones.
    private func teleport(_ index: Int) -> Bool {
        guard !world.kronosMoved || roll() < 96,
              let spot = here.neighbors.shuffled().first(where: { free($0, 0xf387) }) else { return false }
        effect(2, tile: things[index].tile)
        things[index].position = spot
        world.kronosMoved = true
        say("Kronos Teleported!")
        return true
    }

    /// Whether a single shot is strong enough to tear a body apart.
    func tears(_ index: Int, _ hit: Hit, distance: Int) -> Bool {
        guard distance == 1, player.weapon != Weapon.extinguisher, let stats = things[index].stats else { return false }
        let remaining = stats.health + stats.armor - hit.total
        return remaining <= stats.gibLimit || remaining <= 0 && things[index].breed == Species.kronos
    }

    private func wound(_ index: Int, _ hit: Hit, torn: Bool = false) {
        guard var stats = things[index].stats, let species = things[index].species else { return }
        stats.hurt(hit)
        things[index].stats = stats
        if stats.health > 0 {
            actorFrame[index] = 6
            play(species.pain)
        } else {
            actorFrame[index] = nil
            say("\(things[index].name) died!")
            kill(index, overkill: torn)
        }
    }

    private func kill(_ index: Int, overkill: Bool = false) {
        let monster = things[index]
        guard let stats = monster.stats, let type = monster.breed else { return }
        // These explode or vanish instead of leaving a corpse.
        let gibbed = overkill || [Species.revenant, Species.cyberdemon, Species.kronos].contains(type)
        things[index].linked = false
        things[index].active = false
        things[index].dead = true
        things[index].gibbed = gibbed
        if gibbed { things[index].hidden = true }
        if let sound = overkill ? 5091 : Species.all[type].death.randomElement() { play(sound) }
        gain(stats.experience)
        drop(index)
        switch type {
        case Species.painElemental: split(index)
        case Species.revenant: explode(monster.tile)
        case Species.cyberdemon:
            trigger(19 * 32 + 18, 256)
            if !overkill {
                world.bossDefeated = true
                for (offset, delay) in [(16, 33), (-16, 66), (0, 0)] {
                    explode(monster.tile, offset: offset, delay: delay)
                }
            }
        case Species.kronos: trigger(31, 256)
        default: break
        }
    }

    /// Releases the two monsters stored after this one in the map.
    private func split(_ index: Int) {
        guard !things[index].split else { return }
        things[index].split = true
        let origin = things[index].position
        let around = [2, 0, 1, 3].map { origin.neighbors[$0] }
        for (child, spots) in [(index + 1, [origin]), (index + 2, around)] {
            guard things.indices.contains(child), things[child].stats != nil else { continue }
            if let spot = spots.first(where: { free($0, Mask.monster) }) {
                things[child].position = spot
                things[child].hidden = false
                things[child].linked = true
            } else {
                things[child].gibbed = true
            }
        }
    }

    private func drop(_ index: Int) {
        let monster = things[index]
        guard !monster.dropped, let definition = monster.definition,
              ![Species.hound, Species.cyberdemon, Species.kronos].contains(definition.subtype),
              roll() >= 51 else { return }
        things[index].dropped = true
        let value = roll()
        let some = value < 76, rare = roll() < 15
        let ammo = rare ? Kind.ammoPile : Kind.ammo
        let medkit = (Kind.supply, rare ? 26 : 25), credits = (Kind.item, 23)
        let item: (Int, Int)
        if Bool.random() {
            let bonus = [294: 3, 467: 8, 640: 13][definition.parameter] ?? 0
            item = (Kind.item, value < 115 ? 20 : value < 230 ? 21 : value < 230 + bonus ? 23 : 22)
        } else {
            switch definition.subtype {
            case Species.zombie: item = (ammo, some ? 2 : 1)
            case Species.commando: item = (some ? Kind.ammoPile : ammo, 1)
            case Species.cacodemon: item = medkit
            case Species.painElemental: item = credits
            case Species.revenant: item = (ammo, 3)
            case Species.mancubus: item = (ammo, 4)
            case Species.archvile: item = some ? medkit : credits
            case Species.baron: item = (Kind.ammoPile, some ? 4 : 2)
            default: return
            }
        }
        guard let entry = resources.definition(item.0, item.1) else { return }
        things.append(Thing(x: monster.x, y: monster.y, info: entry.id | (item.0 == Kind.ammoPile ? Thing.pile : 0),
                            definition: entry.value, linked: true))
    }

    /// Destroys a target the way the original does for its type.
    func destroy(_ target: Target) {
        guard vulnerable(target), let object = definition(target) else { return }
        guard case .thing(let index) = target else {
            guard case .wall(let index) = target, walls[index].linked else { return }
            walls[index].linked = false
            clearedDoor()
            if let tile = walls[index].position.tile { trigger(tile, 256) }
            return
        }
        guard things[index].linked else { return }
        let tile = things[index].tile
        switch (object.type, object.subtype) {
        case (Kind.monster, _): kill(index)
        case (Kind.breakable, Breakable.crate): openCrate(index)
        default:
            remove(index)
            switch (object.type, object.subtype) {
            case (Kind.fire, _):
                effect(13, tile: tile)
                say("Fire cleared!")
                gain(2)
            case (Kind.breakable, Breakable.barrel): explode(tile)
            case (Kind.breakable, Breakable.door): clearedDoor()
            case (Kind.breakable, Breakable.coupling):
                explode(tile)
                closePortal()
            default: break
            }
        }
    }

    private func clearedDoor() {
        say("Door cleared!")
        gain(1)
    }

    private func closePortal() {
        guard world.couplings.keys.filter({ !things[$0].linked }).count == 2 else { return }
        world.portal = false
        for index in walls.indices {
            guard let wall = walls[index].definition else { continue }
            if wall.matches(Kind.portal, 3) {
                walls[index].texture = 92
                trigger(walls[index].tile, 256)
            } else if wall.matches(Kind.portal, 4) {
                walls[index].texture = 91
            }
        }
    }

    private func openCrate(_ index: Int) {
        let item: (Int, Int)
        switch roll() {
        case 0..<2:
            remove(index)
            say("Trapped!")
            return explode(things[index].tile)
        case 2..<4: item = (Kind.item, 23)
        case 4..<12: item = (Kind.item, 22)
        case 12..<24: item = (Kind.supply, 25)
        case 24..<150: item = (Kind.item, 21)
        case 150..<213: item = (Kind.ammo, Int.random(in: 0...4))
        default: return remove(index)
        }
        guard let entry = resources.definition(item.0, item.1) else { return remove(index) }
        things[index].definition = entry.value
        things[index].info = things[index].info & ~511 | entry.id
    }

    /// The blast hurts once the explosion ends, so whatever it sets off explodes after it.
    func explode(_ tile: Int, offset: Int = 0, delay: Int = 0) {
        effect(1, at: .center(tile) + Point(x: offset, y: 0), delay: delay)
        pause(Renderer.effectTime + delay)
        afterMotion { game in
            let damage = roll() / 11 + 5
            game.splash(tile, Hit(damage: damage, armorDamage: damage), large: false, own: false)
        }
    }

    /// Hurts everything around a tile. Large blasts reach two tiles and spare the player.
    private func splash(_ tile: Int, _ blast: Hit, large: Bool, own: Bool) {
        let radius = large ? 2 : 1
        for dy in -radius...radius {
            for dx in -radius...radius where (dx, dy) != (0, 0) {
                guard let spot = (Point.center(tile) + Point(x: dx, y: dy) * 64).tile else { continue }
                let far = large ? max(abs(dx), abs(dy)) == 2 : dx != 0 && dy != 0
                let hit = far ? blast.scaled(1, 2) : blast
                guard hit.total > 0 else { continue }
                if spot == player.tile {
                    if !large { pain(own ? hit.scaled(192, 256) : hit) }
                    continue
                }
                guard let target = occupants(spot, Mask.attack).first, vulnerable(target),
                      let object = definition(target) else { continue }
                if case .thing(let index) = target, object.type == Kind.monster {
                    if large { effect(4, tile: spot) }
                    say("\(object.name) took \(hit.total) damage!")
                    wound(index, hit)
                } else if object.type == Kind.breakable, object.subtype != Breakable.door, !object.coupling {
                    destroy(target)
                }
            }
        }
    }
}
