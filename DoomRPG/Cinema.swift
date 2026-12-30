import CoreGraphics
import Foundation

enum Chapter: String, Codable { case prologue, epilogue }

/// Plays the pages of a story scene. Times are in milliseconds.
final class Cinema {
    enum Page { case text(String), flight, cast(Cast), credits }

    static let creditsTime = 24750
    private let pages: [Page]
    private var index = 0
    private(set) var time = 0

    init(_ scene: Chapter, game: Game) {
        switch scene {
        case .prologue:
            pages = [.text(Game.prologue[0]), .text(Game.prologue[1]), .flight, .text(Game.prologue[2])]
        case .epilogue:
            let cast = Cast(game.resources) { [weak game] in game?.play($0) }
            pages = game.epilogue.map(Page.text) + (cast.map { [.cast($0)] } ?? []) + [.credits]
        }
    }

    var page: Page? { pages.indices.contains(index) ? pages[index] : nil }

    var music: Int {
        switch page {
        case .cast, .credits: return 5043
        default: return 5039
        }
    }

    func update(_ elapsed: Int) {
        time += elapsed
        switch page {
        case .flight where time > 10000: next()
        case .cast(let cast):
            cast.update(time)
            if time >= cast.end { next() }
        default: break
        }
    }

    /// Finishes the current page early, or moves on when it is complete.
    func tap() {
        switch page {
        case .text(let text) where time < text.count * 25: time = text.count * 25
        case .cast(let cast): time = cast.next(after: time)
        case .credits where time < Self.creditsTime: break
        default: next()
        }
    }

    private func next() {
        index += 1
        time = 0
    }
}

/// The parade of monsters after the ending.
final class Cast {
    static let opening = 2500

    private let stage: Game
    private var steps: [(time: Int, run: () -> Void)] = []
    private var starts: [Int] = []
    private var effectTime = 0
    /// The current time, and the time of the step being run.
    private var clock = 0, now = 0
    /// The name of the monster on stage.
    private(set) var name = ""
    /// The screen fades out during the last 1.5 seconds.
    private(set) var end = opening

    init?(_ resources: Resources, play: @escaping (Int) -> Void) {
        guard let world = try? resources.level("endgame.bsp") else { return nil }
        var session = Session(world: world)
        session.player.tile = world.spawn
        session.player.direction = Point.direction(world.direction)
        session.player.weapons = 0
        guard let stage = try? Game(resources: resources, saved: session) else { return nil }
        stage.debug.aiOff = true
        self.stage = stage
        // The monsters stand next to each other from the start of row 28.
        for tile in (28 * 32 + 1)..<1024 where tile % 32 != 0 && tile % 32 != 31 {
            guard let index = world.things.firstIndex(where: { $0.linked && $0.position.tile == tile }) else { break }
            if world.things[index].stats != nil { present(index) }
        }
        end += 1500
        // Skipped steps stay silent.
        stage.play = { [unowned self] in if clock - now < 500 { play($0) } }
    }

    private func present(_ index: Int) {
        let stage = stage
        let monster = stage.things[index]
        guard let species = monster.species, let type = monster.breed,
              let tile = (stage.here + stage.ahead).tile else { return }
        var time = end
        func step(_ delay: Int, _ run: @escaping () -> Void) {
            time += delay
            steps.append((time, run))
        }
        let spectre = monster.definition?.spectre == true
        func fade(_ delay: Int, _ quarters: Int?) { step(delay) { stage.fade[index] = spectre ? nil : quarters } }
        func effect(_ id: Int) {
            stage.effects = []
            stage.effect(id, tile: tile)
        }

        starts.append(time)
        step(0) { [unowned self] in
            name = monster.name
            effectTime = now
            effect(2)
        }
        fade(200, 1)
        step(0) {
            stage.things[index].position = .center(tile)
            stage.things[index].hidden = false
            stage.actorFrame[index] = 0
        }
        fade(100, 2)
        fade(100, 3)
        fade(100, nil)
        for shot in 0..<species.burst {
            step(shot == 0 ? species.pace : species.pace / 2) {
                stage.actorFrame[index] = 1
                stage.play(species.attack[0])
            }
            step(species.pace) { stage.actorFrame[index] = 0 }
        }
        let explodes = type == Species.revenant || type == Species.cyberdemon
        step(500) { [unowned self] in
            if let sound = species.death.randomElement() { stage.play(sound) }
            if explodes {
                effectTime = now
                effect(1)
                stage.things[index].hidden = true
            } else if type != Species.kronos {
                stage.actorFrame[index] = 4
            }
        }
        step(250) { if type != Species.kronos { stage.actorFrame[index] = 2 } }
        fade(400, 3)
        fade(100, 2)
        fade(100, 1)
        step(100) { [unowned self] in
            stage.things[index].hidden = true
            name = ""
        }
        end = time + 1000
    }

    func update(_ time: Int) {
        clock = time
        while let step = steps.first, step.time <= time {
            now = step.time
            steps.removeFirst()
            step.run()
        }
    }

    /// Skips to the next monster. The opening and the final fade always play.
    func next(after time: Int) -> Int {
        guard time >= Self.opening, time < end - 1500 else { return time }
        return starts.first { $0 > time } ?? end - 1500
    }

    func frame(_ time: Int) -> CGImage? {
        var renderer = Renderer(stage, time: time, elapsed: time - effectTime)
        return renderer.render()
    }
}
