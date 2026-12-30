import Foundation

extension String {
    /// The game's texts mark line breaks with "|".
    var multiline: String { replacingOccurrences(of: "|", with: "\n") }
}

/// Text from the original game.
extension Game {
    static let keyNames = ["Green", "Yellow", "Blue", "Red"]

    static let prologue = [
        """
        You have been dispatched in response to a distress call from Union Aerospace Corporation's \
        research facility on Mars. The base is under attack
        """,
        "by an unknown force and your mission is to acquire intelligence and neutralize the threat.",
        """
        Insertion complete. For further instructions, rendezvous with the other Marines at Junction. \
        Expect heavy resistance. Good luck!
        """
    ]

    /// Shown when the player first picks up a weapon, by weapon ID.
    static let weaponNotes = [
        "You got the Axe!|Zombies beware...",
        "You got the Fire Extinguisher! It uses halon canisters to put out fires.",
        "",
        "You got the Shotgun!",
        "You got the Chaingun! Precise and deadly, but it's an ammo hog.",
        "You got the Super Shotgun! Fierce!",
        "You got the Plasma Gun!",
        "You got the Rocket Launcher!|w00t!",
        "You got the BFG! We could tell you what BFG stands for, but this is a family game."
    ]

    static let credits = """
             CREDITS

        Produced by
        JOHN CARMACK
        KATHERINE A. KANG

        Programming by
        JOHN CARMACK
        JAH RAPHAEL
        HEATH MORRISON

        Design by
        MATTHEW C. ROSS
        DAVID WHITLARK

        Art by
        DAVID WHITLARK
        MATTHEW C. ROSS

        Support by
        BRETT ESTABROOK





        Thanks for
        playing.
        """

    var epilogue: [String] {
        let sectors = session.completed.count + session.cleared.count + session.explored.count
        let score = sectors * 2 + max(0, 5 - session.deaths) * 5
        let (rank, text): (String, String)
        switch score {
        case 80...:
            (rank, text) = ("Master", """
                You have found every secret and killed every monster in the game. This calls for a celebration! \
                Please visit:||doomrpg.com/sarge
                """)
        case 70...:
            (rank, text) = ("Baddy", """
                Nice job. There is only a little more you need to do to achieve Master rank. \
                We have a parade for you at:||doomrpg.com/blues
                """)
        case 50...:
            (rank, text) = ("Average", """
                You've beaten the demons from Hell, but we've seen better. \
                Find out more by visiting:||doomrpg.com/spire
                """)
        default:
            (rank, text) = ("Chump", """
                You've finished the game, barely. There's still much to discover. \
                For a little inspiration to do better next time, visit:||doomrpg.com/hound
                """)
        }
        return ["""
            Congratulations! You've shut down the portal to Hell and stopped the demonic invasion.||Rank: \(rank)
            """, text]
    }
}
