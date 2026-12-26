import Foundation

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

    static let monsters = [
        Stats(5, 4, 13, 13, 13, 13), Stats(7, 3, 12, 14, 12, 12),
        Stats(10, 5, 14, 7, 13, 12), Stats(9, 4, 13, 14, 13, 13),
        Stats(6, 3, 14, 6, 15, 15), Stats(10, 5, 14, 16, 12, 13),
        Stats(13, 7, 12, 10, 13, 15), Stats(15, 8, 14, 12, 12, 12),
        Stats(13, 8, 16, 14, 15, 15), Stats(20, 10, 16, 14, 15, 15),
        Stats(18, 9, 15, 17, 14, 16), Stats(25, 15, 16, 15, 15, 15),
        Stats(255, 255, 45, 30, 35, 40), Stats(255, 250, 30, 35, 40, 55)
    ]

    static func monster(_ definition: Definition) -> Stats? {
        guard definition.type == 1, monsters.indices.contains(definition.subtype) else { return nil }
        let base = monsters[definition.subtype]
        let scale = max(1, definition.parameter)
        func scaled(_ value: Int) -> Int {
            let variation = scale / 4
            let factor = scale - variation + variation * 2 * Int.random(in: 0...255) / 256
            return min(255, max(1, value * factor / 256))
        }
        let armor = scaled(base.armor)
        let defense = max(1, base.defense * armor / base.armor)
        return Stats(scaled(base.health), armor, defense, scaled(base.strength),
                     scaled(base.agility), scaled(base.accuracy))
    }

    var experience: Int {
        ((defense + strength) * 5 + (agility + accuracy) * 3 + (maxHealth + maxArmor) * 5 + 49) / 50
    }

    mutating func hurt(_ damage: Int, _ armorDamage: Int) {
        let absorbed = min(armor, armorDamage)
        armor -= absorbed
        health = max(0, health - damage - armorDamage + absorbed)
    }
}

struct Weapon {
    let name: String
    let minimum, maximum, range, accuracy, ammo, cost, armorDamage: Int
    let shots: Int

    init(_ name: String, _ minimum: Int, _ maximum: Int, _ range: Int, _ accuracy: Int,
         _ ammo: Int, _ cost: Int, _ armorDamage: Int, shots: Int = 1) {
        self.name = name
        self.minimum = minimum
        self.maximum = maximum
        self.range = range
        self.accuracy = accuracy
        self.ammo = ammo
        self.cost = cost
        self.armorDamage = armorDamage
        self.shots = shots
    }

    static let all = [
        Weapon("Axe", 3, 12, 0, 70, 0, 0, 25),
        Weapon("Fire Extinguisher", 1, 2, 0, 100, 0, 1, 204),
        Weapon("Pistol", 6, 7, 5, 80, 1, 1, 102),
        Weapon("Shotgun", 6, 10, 2, 80, 2, 1, 128),
        Weapon("Chaingun", 3, 6, 3, 90, 1, 3, 102, shots: 3),
        Weapon("Super Shotgun", 12, 18, 1, 90, 2, 2, 51),
        Weapon("Plasma Gun", 6, 8, 4, 90, 4, 3, 230, shots: 3),
        Weapon("Rocket Launcher", 15, 36, 8, 70, 3, 1, 128),
        Weapon("BFG", 60, 105, 8, 100, 4, 15, 76),
        Weapon("Hell Hound", 5, 9, 0, 75, 5, 0, 25),
        Weapon("Cerberus", 8, 12, 0, 75, 5, 0, 25),
        Weapon("Demon Wolf", 15, 18, 0, 75, 5, 0, 25),
        Weapon("Melee", 3, 5, 0, 90, 0, 0, 128),
        Weapon("Melee", 4, 7, 0, 80, 0, 0, 128),
        Weapon("Melee", 5, 15, 0, 70, 0, 0, 128),
        Weapon("Missile", 4, 10, 3, 85, 0, 0, 128),
        Weapon("Boss missile", 10, 20, 3, 75, 0, 0, 128),
        Weapon("Rocket", 15, 30, 2, 80, 0, 0, 128)
    ]

    static let attacks = [2, 3, 12, 13, 4, 4, 15, 12, 13, 14, 13, 12, 15, 13,
                          15, 14, 7, 12, 7, 3, 15, 15, 16, 17, 7, 17, 12, 13]
    static let bursts = [1, 1, 3, 1, 3, 1, 3, 1, 1, 1, 1, 1, 1, 3]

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

    func attack(from source: Stats, to target: inout Stats, distance: Int, type: Int,
                count: Int, berserk: Bool = false) -> Int {
        let excess = distance * distance - range * range - 1
        if range == 0 && excess > 0 { return 0 }
        let penalties = (1...8).filter { $0 * $0 < excess }.count
        let hit = source.accuracy * 128 / max(1, target.agility) + accuracy * 256 / 200
        let chance = ammo == 2 ? hit : hit - penalties * (hit * 76 / 256)
        var total = 0
        for _ in 0..<count {
            let roll = Int.random(in: 0...255)
            guard roll < chance else { continue }
            let strength = minimum * 256 + Int.random(in: 0...255) * (maximum - minimum)
            var damage = strength * (source.strength * 256 / max(1, target.defense)) / 256
            if roll < chance / 20 { damage *= 2 }
            if berserk { damage *= 3 }
            damage = damage * multiplier(type) / 256
            damage = max(256, min(255744, damage - penalties * (damage * 76 / 256)))
            let armor = damage * armorDamage / 256
            let hp = (damage - armor + 128) / 256
            let ap = (armor + 128) / 256
            target.hurt(hp, ap)
            total += hp + ap
        }
        return total
    }
}

struct Player: Codable {
    var stats = Stats(30, 0, 16, 12, 14, 16)
    var tile = 0, direction = 0
    var weapon = 2, weapons = 4, disabled = 0
    var ammo = [0, 8, 0, 0, 0, 0]
    var items = [0, 0, 0, 0, 0]
    var credits = 0, keys = 0, experience = 0, level = 1, berserk = 0, turns = 0
    var notes: [String] = []
    var current: Weapon { Weapon.all[weapon] }
    var nextLevel: Int { level * 20 + 60 }

    init() { stats.maxArmor = 20 }

    mutating func gain(_ amount: Int) {
        experience = max(0, experience + amount)
        while experience >= nextLevel {
            experience -= nextLevel
            level += 1
            stats.maxHealth = min(99, stats.maxHealth + Int.random(in: 3...5))
            stats.maxArmor = min(99, stats.maxArmor + Int.random(in: 3...5))
            stats.defense = min(99, stats.defense + Int.random(in: 1...2))
            stats.strength = min(99, stats.strength + Int.random(in: 1...2))
            stats.accuracy = min(99, stats.accuracy + Int.random(in: 1...2))
            stats.agility = min(99, stats.agility + Int.random(in: 1...2))
            stats.health = stats.maxHealth
        }
    }

    mutating func changeWeapon(_ step: Int) {
        for offset in 1...12 {
            let id = (weapon + 12 + step * offset) % 12
            let candidate = Weapon.all[id]
            if weapons & (1 << id) != 0 && ammo[candidate.ammo] >= candidate.cost {
                weapon = id
                return
            }
        }
    }
}
