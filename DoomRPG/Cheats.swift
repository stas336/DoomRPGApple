import Foundation

/// Switches from the original debug menu. They last until the game is closed.
struct Debug {
    var noclip = false
    var aiOff = false
    var god = false
    var speeds = false
    var skipStretch = false
    var skipLines = false
    var skipSprites = false
    var onlyRender = false
}

extension Game {
    static let maps = [
        ("Intro", "intro"), ("Junction", "junction"), ("Sector 1", "level01"), ("Sector 2", "level02"),
        ("Sector 3", "level03"), ("Sector 4", "level04"), ("Sector 5", "level05"), ("Sector 6", "level06"),
        ("Sector 7", "level07"), ("Des. Junction", "junction_destroyed"), ("Reactor", "reactor"),
        ("Credits", "endgame"), ("Items", "items")
    ]

    func warp(_ map: String) {
        session.stopScripts()
        begin()
        leave(Exit(map: "\(map).bsp"))
        settle()
    }

    func giveAmmo(_ amount: Int = 10) {
        for index in player.ammo.indices { player.add(amount, to: \.ammo[index]) }
    }

    /// Every weapon, with the Demon Wolf as the dog.
    func giveWeapons() { player.weapons = 0x9ff }

    func giveAll() {
        giveWeapons()
        giveAmmo()
        player.keys = 15
        for index in player.items.indices { player.add(5, to: \.items[index]) }
        player.credits += 20
        say("give all")
    }

    func giveHealth() {
        player.stats.maxHealth = 99
        player.stats.health = 99
        player.stats.maxArmor = 99
        player.stats.armor = 99
        say("Health & Armor!")
    }

    func giveLevel() {
        player.experience += player.nextLevel
        showLevelUp()
    }
}
