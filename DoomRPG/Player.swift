import Foundation

struct Player: Codable {
    var stats = Stats(30, 0, 16, 12, 14, 16)
    var tile = 0, direction = 0
    var weapon = 2, weapons = 4, disabled = 0
    var ammo = [0, 8, 0, 0, 0, 0]
    var items = [0, 0, 0, 0, 0]
    var credits = 0, keys = 0, experience = 0, level = 1, berserk = 0
    /// Counters for the current sector.
    var moves = 0, gained = 0
    var notes: [String] = []
    var current: Weapon { Weapon.all[weapon] }
    var nextLevel: Int { level * 20 + 60 }
    var alive: Bool { stats.health > 0 }
    func has(_ weapon: Int) -> Bool { weapons.has(1 << weapon) }

    /// The bits of the three dogs in `weapons`.
    static let dogs = 0xe00

    init() { stats.maxArmor = 20 }

    /// Nothing the player carries goes above 99.
    mutating func add(_ amount: Int, to supply: WritableKeyPath<Player, Int>) {
        self[keyPath: supply] = min(99, self[keyPath: supply] + amount)
    }

    /// Raises the level and returns the summary shown to the player.
    mutating func levelUp() -> String {
        experience -= nextLevel
        level += 1
        var text = "Level up!|Level: \(level)|"
        func raise(_ name: String, _ stat: WritableKeyPath<Stats, Int>, _ range: ClosedRange<Int>) {
            let amount = min(99 - stats[keyPath: stat], Int.random(in: range))
            guard amount > 0 else { return }
            stats[keyPath: stat] += amount
            text += "\(name): +\(amount)|"
        }
        raise("Max Health", \.maxHealth, 3...5)
        raise("Max Armor", \.maxArmor, 3...5)
        raise("Defense", \.defense, 1...2)
        raise("Strength", \.strength, 1...2)
        raise("Agility", \.agility, 1...2)
        raise("Accuracy", \.accuracy, 1...2)
        stats.health = stats.maxHealth
        return text + "|Health restored."
    }

    mutating func removeWeapons() {
        disabled = weapons
        weapons = 0
        weapon = 0
    }

    mutating func restoreWeapons() {
        if weapons.has(Self.dogs) { disabled &= ~Self.dogs }
        weapons |= disabled
        disabled = 0
        if !has(weapon) { changeWeapon(1) }
    }

    mutating func changeWeapon(_ step: Int) {
        for offset in 1...12 {
            let id = (weapon + 12 + step * offset) % 12
            let candidate = Weapon.all[id]
            if has(id) && (candidate.cost == 0 || ammo[candidate.ammo] > 0) {
                weapon = id
                return
            }
        }
    }
}

extension Game {
    func act(_ action: Action, onMap: Bool = false) {
        guard session.ready else { return }
        begin()
        switch action {
        case .left, .right:
            motion.camera = (here, player.direction)
            player.direction = (player.direction + (action == .left ? 1 : 3)) % 4
            if !debug.onlyRender {
                afterMotion { $0.trigger($0.player.tile, $0.facing | 1024) }
            }
        case .next, .previous: player.changeWeapon(action == .next ? 1 : -1)
        case .forward: move(0, onMap: onMap)
        case .strafeLeft: move(1, onMap: onMap)
        case .backward: move(2, onMap: onMap)
        case .strafeRight: move(3, onMap: onMap)
        case .use: use()
        case .wait:
            say("Turn passed.")
            endTurn()
        }
        settle()
    }

    /// Whatever burns the player keeps burning on every turn spent on its tile.
    private func endTurn() {
        touch(Mask.burning)
        session.monstersTurn = true
    }

    private func move(_ offset: Int, onMap: Bool) {
        let direction = (player.direction + offset) % 4
        let start = here, end = start + Point.directions[direction] * 64
        if debug.onlyRender {
            motion.camera = (start, player.direction)
            player.tile = end.tile ?? player.tile
            return
        }
        guard let target = end.tile, debug.noclip || trace(start, end, Mask.move).isEmpty else {
            if onMap { session.monstersTurn = true }
            return
        }
        abortMove = false
        trigger(player.tile, [32, 16, 128, 64][direction] | 1024)
        // Once the script pauses, it's too late to abort. A jump replaces the step.
        guard debug.noclip || !abortMove, session.arrival == nil else { return }
        motion.camera = (start, player.direction)
        player.tile = target
        session.arrival = [8, 4, 2, 1][direction]
    }

    /// Finishes pending work in order once no script, prompt, or delay holds it up.
    /// A paced game also stops for every movement.
    func settle() {
        while !paced || motion.duration == 0 {
            if !later.isEmpty {
                let work = later
                later = []
                work.forEach { $0(self) }
                continue
            }
            // Monsters attack one after another, starting with the last.
            if let attack = attacks.popLast() {
                perform(attack)
                continue
            }
            guard session.ready else { return }
            // A jump arrives twice, once for the step it replaces, and each arrival takes a turn.
            if session.monstersTurn && session.exit == nil {
                session.monstersTurn = false
                advance()
            } else if let entry = session.arrival {
                session.arrival = nil
                guard canJump() else { continue }
                trigger(player.tile, entry | facing | 1024)
                guard player.alive else { return }
                visit()
                touch(Mask.all)
                session.monstersTurn = true
            } else if let exit = session.exit {
                session.exit = nil
                guard canJump() else { continue }
                leave(exit)
            } else {
                return
            }
        }
    }

    func afterMotion(_ work: @escaping (Game) -> Void) {
        if paced { later.append(work) } else { work(self) }
    }

    /// Goes through everything that is left without stopping for movement.
    func finish() {
        let pace = paced
        paced = false
        motion = Motion()
        settle()
        motion = Motion()
        paced = pace
    }

    func touch(_ mask: Int) {
        for case .thing(let index) in occupants(player.tile, mask) where player.alive {
            reach(index)
        }
    }

    /// Picks an item up, or burns the player.
    private func reach(_ index: Int) {
        guard let item = things[index].definition else { return }
        let id = item.subtype, amount = item.parameter
        var sound = 5060
        switch item.type {
        case Kind.item:
            switch id {
            case 20:
                guard player.stats.health < player.stats.maxHealth else { return say("Health at maximum") }
                player.stats.heal(amount)
            case 21:
                guard player.stats.armor < player.stats.maxArmor else { return say("Armor at maximum") }
                player.stats.repair(amount)
            case 22, 23: player.credits += amount
            case 24 where amount < 4: player.keys |= 1 << amount
            default: break
            }
        case Kind.supply:
            guard (25...29).contains(id) else { return }
            guard player.items[id - 25] < 99 else { return say("Can't hold more \(item.name)s") }
            player.items[id - 25] += 1
            if id > 26 { sound = 5062 }
        case Kind.weapon:
            guard id < 9 else { return }
            if !(player.weapons | player.disabled).has(1 << id), !Self.weaponNotes[id].isEmpty { ask(Self.weaponNotes[id]) }
            if !player.has(id) { player.weapon = id }
            player.weapons |= 1 << id
            let weapon = Weapon.all[id]
            if weapon.cost > 0 { player.add(amount, to: \.ammo[weapon.ammo]) }
            if id > 1 { sound = 5057 }
        case Kind.ammo, Kind.ammoPile:
            guard id < 6 else { return }
            guard player.ammo[id] < 99 else { return say("Ammo at maximum") }
            player.add(amount, to: \.ammo[id])
        case Kind.fire:
            pain(1, 2)
            return say("It burns!")
        case Kind.lava:
            pain(10, 10)
            return say("It really burns!!")
        default: return
        }
        remove(index)
        say("Got \(item.name)")
        play(sound)
    }

    func useItem(_ index: Int) {
        guard session.ready, player.items.indices.contains(index), player.items[index] > 0 else { return }
        begin()
        let healthy = player.stats.health == player.stats.maxHealth
        switch index {
        case 0, 1:
            guard !healthy else { return say("Health full.") }
            let amount = resources.definition(Kind.supply, index + 25)?.value.parameter ?? 10
            player.stats.heal(amount)
            play(5134)
        case 2:
            guard !healthy || player.stats.armor < player.stats.maxArmor else { return say("Health and armor full.") }
            player.stats.restore()
            play(5062)
        case 3:
            player.berserk += 31
            say("Berserker activated!")
            play(5062)
        default:
            guard capture() else { return }
        }
        player.items[index] -= 1
        session.monstersTurn = true
        settle()
    }

    private func capture() -> Bool {
        func fail(_ reason: String) -> Bool {
            say(reason)
            return false
        }
        guard let target = trace(here, here + ahead, Mask.attack).first else { return fail("No dog within range") }
        guard case .thing(let index) = target, let stats = things[index].stats,
              let dog = things[index].definition else { return fail("Bad target for Dog Collar") }
        guard dog.subtype == Species.hound else { return fail("Dog Collar won't fit \(dog.name)") }
        remove(index)
        things[index].active = false
        things[index].gibbed = true
        spray(.capture, 0xffffff)
        player.weapon = Weapon.dog + (dog.parameter == 294 ? 0 : dog.parameter == 467 ? 1 : 2)
        player.weapons = player.weapons & ~Player.dogs | 1 << player.weapon
        player.ammo[5] = min(99, stats.health * 5)
        ask("You captured|the \(dog.name)!")
        play(5134)
        return true
    }

    private func use() {
        if let tile = (here + ahead).tile {
            skipTurn = false
            if trigger(tile, 1280) {
                if !skipTurn { endTurn() }
                return
            }
        }
        let hits = trace(here, here + ahead * 8, Mask.attack)
        if let first = hits.first(where: { !underfoot($0) }), let target = victim(first, hits) {
            if fire(at: target) {
                afterMotion { game in
                    game.motion.lingers = game.paced
                    game.pause()
                    game.endTurn()
                }
            }
        } else {
            say("Nothing to use")
            play(5065)
        }
    }

    private func victim(_ target: Target, _ hits: [Target]) -> Target? {
        switch type(target) {
        case Kind.monster: return target
        case Kind.fire: return player.weapon == Weapon.extinguisher ? target : nil
        case Kind.breakable: return definition(target)?.parameter.has(1 << player.weapon) == true ? target : nil
        case Kind.door:
            // A monster standing in a doorway can be hit through the door.
            return hits.first { type($0) == Kind.monster && tile($0) == tile(target) }
        default: return nil
        }
    }

    func gain(_ amount: Int) {
        say("Gained \(amount) XP!")
        player.experience = max(0, player.experience + amount)
        player.gained += amount
        while player.experience >= player.nextLevel {
            showLevelUp()
        }
    }

    func showLevelUp() {
        ask(player.levelUp(), music: 5043)
    }

    func pain(_ damage: Int, _ armorDamage: Int) { pain(Hit(damage: damage, armorDamage: armorDamage)) }

    /// Shows that something hit the player, or the dog that is shielding them.
    func flinch() {
        guard player.alive, !debug.god, world.bossDefeated != true else { return }
        hurt = true
        play(shielded ? 5089 : 5081)
        if shielded { spray(.dog, 0x880000) }
    }

    private var shielded: Bool { player.weapon >= Weapon.dog && player.ammo[5] > 0 }

    /// Takes the damage of a hit, which the player has already `felt` if it was shown before.
    func pain(_ hit: Hit, felt: Bool = false) {
        let total = hit.total
        guard total > 0, player.alive, !debug.god, world.bossDefeated != true else { return }
        if !felt { flinch() }
        let prefix = hit.critical ? "Crit! " : ""
        if shielded {
            player.ammo[5] = max(0, player.ammo[5] - total)
            guard player.ammo[5] == 0 else { return say("\(prefix)Dog took \(total) damage!") }
            say("\(prefix)Dog took \(total) damage! Dog died!")
            play(5090)
            // The second frame of each dog sprite is its corpse.
            things.append(Thing(x: here.x, y: here.y, info: player.weapon + 11 | 2 << 9 | 0x80000000))
            player.weapons &= ~Player.dogs
            player.changeWeapon(1)
            return
        }
        say("\(prefix)\(total) damage!")
        let before = player.stats
        player.stats.hurt(hit)
        let old = before.health * 256 / before.maxHealth, new = player.stats.health * 256 / before.maxHealth
        if !player.alive {
            died()
        } else if old > 26 && new <= 26 {
            say("Near Death!")
        } else if old > 78 && new <= 78 {
            say("Low Health!")
        } else if before.armor > 0 && player.stats.armor == 0 {
            say("Armor Gone!")
        }
    }

    func died() {
        session.deaths += 1
        shake = true
        play([5058, 5059].randomElement()!)
    }
}
