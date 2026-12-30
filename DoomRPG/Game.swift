import Foundation

enum Action {
    case forward, backward, strafeLeft, strafeRight, left, right, use, wait, next, previous
}

struct Prompt: Codable {
    let text: String
    var password: String? = nil
    var shop: Int? = nil
    /// The theme that plays while the prompt is open.
    var music: Int? = nil
    /// Going back abandons the rest of the script.
    var cancellable = false
    var canGoBack: Bool { cancellable || password != nil }
}

struct Script: Codable {
    let mask, state, end: Int
    var index: Int

    // An event packs its tile, its commands and the state that decides which of them run.
    static func state(of event: Int) -> Int { event >> 25 & 15 }
    static func commands(in event: Int) -> Range<Int> {
        let start = (event >> 10) & 511
        let count = (event >> 19) & 63
        return start..<(start + count)
    }

    func matches(_ condition: Int) -> Bool {
        let keys = condition & 0xf000
        guard keys == 0 || keys == mask & 0xf000, condition & mask != 0 else { return false }
        if state == 0 { return condition & 0x1ff0000 == 0 }
        return condition.has(1 << (15 + state))
    }
}

/// A destination map. Position 0 is the map's own spawn point.
struct Exit: Codable {
    var map = "junction.bsp"
    var position = 0
    var summary = false
}

/// Play time in milliseconds and moves. The totals leave out the current sector.
struct Record: Codable {
    var time = 0
    var totalTime = 0
    var totalMoves = 0

    static func format(_ time: Int) -> String {
        let seconds = time / 1000
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

extension KeyedDecodingContainer {
    /// Saves from earlier versions have no record.
    func decode(_ type: Record.Type, forKey key: Key) throws -> Record {
        try decodeIfPresent(type, forKey: key) ?? Record()
    }
}

struct Session: Codable {
    var player = Player()
    var map = "intro.bsp"
    var world: Level
    var scripts: [Script] = []
    var prompts: [Prompt] = []
    var message = ""
    /// A lasting message set by the map.
    var status = ""
    var delay = 0
    // Work that waits until scripts and prompts are finished.
    var arrival: Int?
    var exit: Exit?
    var monstersTurn = false
    // Where to go after dying.
    var checkpoint = Player()
    var retreat = Exit()
    var nextRetreat: Exit?
    // Level IDs for the final rank.
    var completed = Set<Int>()
    var cleared = Set<Int>()
    var explored = Set<Int>()
    var deaths = 0
    var record = Record()
    var scene: Chapter?

    var prompt: Prompt? { prompts.first }
    /// Whether scripts can run.
    var free: Bool { scene == nil && prompts.isEmpty && delay == 0 }
    var ready: Bool { free && player.alive }

    mutating func stopScripts() {
        scripts = []
        prompts = []
        delay = 0
    }

    var valid: Bool {
        for player in [player, checkpoint] {
            guard (0..<1024).contains(player.tile), (0..<4).contains(player.direction),
                  (0..<12).contains(player.weapon), player.ammo.count == 6, player.items.count == 5 else { return false }
        }
        guard world.blocks.count == 1024, world.planes.count == 2048,
              world.barriers.values.joined().allSatisfy({ world.walls.indices.contains($0) }),
              world.visited.allSatisfy({ (0..<1024).contains($0) }),
              world.portalMonster.map({ world.things.indices.contains($0) }) != false,
              world.couplings.keys.allSatisfy({ world.things.indices.contains($0) }),
              world.events.values.allSatisfy({ Script.commands(in: $0).upperBound <= world.commands.count }),
              scripts.allSatisfy({ $0.index >= 0 && $0.index <= $0.end && $0.end <= world.commands.count }),
              prompts.allSatisfy({ $0.shop.map { Game.prices.indices.contains($0) } != false }) else { return false }
        return world.things.allSatisfy { thing in
            guard thing.stats != nil else { return true }
            return (0...1).contains(thing.attackIndex) &&
                thing.definition.map { $0.type == Kind.monster && Species.all.indices.contains($0.subtype) } == true
        }
    }
}

/// Movement for the display to play back. The rules have already applied it.
struct Motion {
    /// How long moving one tile, turning, or opening a door takes, in milliseconds.
    static let stepTime = 160

    /// Where the camera started.
    var camera: (position: Point, direction: Int)?
    /// Doors that open (true) or close, by line.
    var doors: [Int: Bool] = [:]
    /// An attack that plays shot by shot. Its result waits for the last one.
    var volley: Volley?
    /// Sounds and effects that belong to a moment of this movement, in order.
    var cues: [(time: Int, run: (Game) -> Void)] = []
    /// Extra time for whatever has to be seen before the turn goes on.
    var pause = 0
    /// The turn also waits for the particles.
    var lingers = false
    /// Every position a monster passed, by thing.
    var monsters: [Int: [Point]] = [:]

    /// Whether the player is attacking.
    var shot: Bool { volley != nil && volley?.attacker == nil }

    var duration: Int {
        let steps = monsters.values.map { $0.count - 1 }.max() ?? 0
        let moves = max(steps, camera == nil && doors.isEmpty ? 0 : 1) * Self.stepTime
        return max(moves, pause, volley?.duration ?? 0)
    }

    /// How much of the first step is left, from 1 to 0.
    static func rest(at time: Int) -> Double { 1 - Double(max(0, min(time, stepTime))) / Double(stepTime) }

    func position(of monster: Int, at time: Int) -> Point? {
        guard let path = monsters[monster], let last = path.last else { return nil }
        let step = max(0, time) / Self.stepTime
        guard step + 1 < path.count else { return last }
        let part = max(0, time) % Self.stepTime, start = path[step], end = path[step + 1]
        return Point(x: start.x + (end.x - start.x) * part / Self.stepTime,
                     y: start.y + (end.y - start.y) * part / Self.stepTime)
    }
}

/// The shots of one attack, for the display. Times are in milliseconds from its start.
struct Volley {
    struct Shot {
        /// When the attacker strikes the pose, and when the shot leaves and lands.
        let start, launch, landing: Int
        let from, to: Point
    }

    /// The thing that attacks, or nil for the player.
    let attacker: Int?
    /// The frame and length of the pose.
    let frame, pose: Int
    let missile: Missile?
    var shots: [Shot] = []
    var duration = 0

    func posing(at time: Int) -> Bool { shots.contains { ($0.start..<$0.start + pose).contains(time) } }

    /// The missiles in the air.
    func missiles(at time: Int) -> [Thing] {
        guard let sprite = missile?.sprite else { return [] }
        return shots.filter { ($0.launch..<$0.landing).contains(time) }.map { shot in
            let part = time - shot.launch, whole = shot.landing - shot.launch
            return Thing(x: shot.from.x + (shot.to.x - shot.from.x) * part / whole,
                         y: shot.from.y + (shot.to.y - shot.from.y) * part / whole, info: sprite)
        }
    }
}

final class Game {
    let resources: Resources
    var session: Session
    var player: Player {
        _read { yield session.player }
        _modify { yield &session.player }
    }
    var world: Level {
        _read { yield session.world }
        _modify { yield &session.world }
    }
    var things: [Thing] {
        _read { yield session.world.things }
        _modify { yield &session.world.things }
    }
    var walls: [Wall] {
        _read { yield session.world.walls }
        _modify { yield &session.world.walls }
    }
    var play: (Int) -> Void = { _ in }
    // Effects of the last action, for the renderer.
    var fired = false
    var hurt = false
    var shake = false
    var actorFrame: [Int: Int] = [:]
    var effects: [Effect] = []
    var particles: [Particle] = []
    var motion = Motion()
    /// The time in milliseconds, for effects and particles.
    var clock: () -> Int = { 0 }
    /// Stops after each movement so the display can play it. Call `settle` to go on.
    var paced = false
    /// What happens once the current movement ends.
    var later: [(Game) -> Void] = []
    var attacks: [Attack] = []
    /// Things that are partly transparent, in quarters.
    var fade: [Int: Int] = [:]
    // State of the action being resolved.
    var abortMove = false
    var skipTurn = false
    var running = false
    var debug = Debug()
    /// Jumps and map changes since the player last did something.
    var jumps = 0
    /// Milliseconds until a monster makes a sound.
    private var silence = 8000

    init(resources: Resources, saved: Session? = nil) throws {
        self.resources = resources
        if let saved {
            guard saved.valid else { throw DataError.invalid("save file") }
            session = saved
        } else {
            session = Session(world: try resources.level("intro.bsp"))
            session.scene = .prologue
            spawn(0)
        }
    }

    func spawn(_ position: Int) {
        silence = 8000
        player.tile = position == 0 ? world.spawn : position & 1023
        player.direction = Point.direction(position == 0 ? world.direction : position >> 10)
        player.moves = 0
        player.gained = 0
        player.berserk = 0
        player.notes = []
        if player.disabled != 0 { player.restoreWeapons() }
        session.checkpoint = player
        session.retreat = session.nextRetreat ?? Exit()
        session.nextRetreat = nil
        if world.id == 2 { revealMap() } else { visit() }
        trigger(player.tile, 0x40f | facing)
        settle()
    }

    /// Restarts from the state in which the player entered the sector.
    func retry(atJunction: Bool) {
        endRecord()
        let exit = atJunction ? session.retreat : Exit(map: session.map)
        player = session.checkpoint
        begin()
        session.nextRetreat = session.retreat
        changeMap(exit)
    }

    /// Adds the time and moves in this sector to the totals.
    func endRecord() {
        session.record.totalTime += session.record.time
        session.record.totalMoves += player.moves
        session.record.time = 0
        player.moves = 0
    }

    func finishScene() {
        session.scene = nil
        resume()
    }

    /// Lets a random active monster make a sound once in a while.
    func idle(_ elapsed: Int) {
        silence -= elapsed
        guard silence <= 0, session.ready else { return }
        let types = things.filter(\.awake).compactMap(\.breed)
        guard let type = types.randomElement() else { return }
        silence = 6000 + max(0, roll() * 64 - 1000 * types.count)
        if let sound = Species.all[type].idle { play(sound) }
    }

    var facing: Int { [0x20000000, 0x10000000, 0x80000000, 0x40000000][player.direction] }
    /// The center of the player's tile, and the way to the next one.
    var here: Point { .center(player.tile) }
    var ahead: Point { Point.directions[player.direction] * 64 }

    /// Clears what the last action left on screen.
    func begin() {
        jumps = 0
        session.message = ""
        clearEffects()
    }

    /// Counts a jump or a map change. Returns false, and stops the scripts, when they go round in circles.
    func canJump() -> Bool {
        jumps += 1
        guard jumps > 64 else { return true }
        interrupt()
        return false
    }

    func interrupt() {
        session.scripts = []
        session.arrival = nil
        session.exit = nil
        say("Event loop interrupted")
    }

    func say(_ text: String) {
        let lines = session.message.split(separator: "\n").suffix(4) + [Substring(text)]
        session.message = lines.joined(separator: "\n")
    }

    /// Shows a page of text, or a store, once the current ones are closed.
    func ask(_ text: String, password: String? = nil, shop: Int? = nil, music: Int? = nil,
             cancellable: Bool = false) {
        session.prompts.append(Prompt(text: text, password: password, shop: shop, music: music,
                                      cancellable: cancellable))
    }

    func visit() {
        let column = player.tile % 32, row = player.tile / 32
        for y in max(0, row - 1)...min(31, row + 1) {
            for x in max(0, column - 1)...min(31, column + 1) {
                let tile = y * 32 + x
                if tile == player.tile || world.blocks[tile] & 2 == 0 { world.visited.insert(tile) }
            }
        }
    }

    func revealMap() {
        for index in walls.indices where !walls[index].flags.has(32) {
            walls[index].flags.set(128)
            if walls[index].texture == 7, let tile = walls[index].position.tile {
                world.visited.insert(tile)
            }
        }
        for index in things.indices { things[index].seen = true }
    }

    /// Looks around without drawing, since the display may not have shown this view yet.
    func look() {
        var view = Renderer(self)
        view.drawScene()
    }

    /// Records what the renderer drew. Monsters wake up when the player sees them.
    func see(walls lines: Set<Int>, things sprites: Set<Int>) {
        for index in lines where !walls[index].flags.has(160) { walls[index].flags.set(128) }
        var loudest = -1
        for index in sprites {
            if !things[index].seen { things[index].seen = true }
            guard !debug.noclip, !debug.aiOff, things[index].asleep, let type = things[index].breed else { continue }
            things[index].active = true
            if !Species.all[type].sight.isEmpty { loudest = max(loudest, type) }
        }
        if loudest >= 0, let sound = Species.all[loudest].sight.randomElement() { play(sound) }
    }

    func remove(_ index: Int) {
        things[index].hidden = true
        things[index].linked = false
    }

    // MARK: Collision

    enum Target: Equatable { case solid, player, wall(Int), thing(Int) }

    /// Entity types that stop a trace, one bit per type.
    enum Mask {
        static let move = 0xf287
        static let attack = 0x5687
        static let monster = 0xff87
        static let place = 0x3f87
        static let facing = 0x1f6ff
        static let burning = 0xc00
        static let all = 0x1feff
    }

    func entity(_ target: Target) -> Entity? {
        switch target {
        case .solid, .player: return nil
        case .wall(let index): return walls[index]
        case .thing(let index): return things[index]
        }
    }

    func definition(_ target: Target) -> Definition? { entity(target)?.definition }
    func tile(_ target: Target) -> Int { entity(target)?.tile ?? player.tile }
    func type(_ target: Target) -> Int {
        switch target {
        case .solid: return Kind.wall
        case .player: return Kind.player
        default: return entity(target)?.type ?? Kind.scenery
        }
    }

    func occupants(_ tile: Int, _ mask: Int) -> [Target] {
        guard world.blocks.indices.contains(tile) else { return [.solid] }
        let barriers = world.barriers[tile] ?? []
        if barriers.isEmpty && world.blocked(tile) { return [.solid] }
        if mask.has(0x100) && tile == player.tile { return [.player] }
        var targets: [Target] = []
        for index in barriers.reversed() where walls[index].linked {
            if let type = walls[index].type, mask.has(1 << type) { targets.append(.wall(index)) }
        }
        for index in world.linked(on: tile).reversed() {
            if let type = things[index].type, mask.has(1 << type) { targets.append(.thing(index)) }
        }
        return targets
    }

    func free(_ point: Point, _ mask: Int) -> Bool {
        point.tile.map { occupants($0, mask).isEmpty } ?? false
    }

    /// Lists everything in the way on a straight line, stopping at walls.
    func trace(_ start: Point, _ end: Point, _ mask: Int, ignoring: Int? = nil) -> [Target] {
        let dx = (end.x >> 6) - (start.x >> 6), dy = (end.y >> 6) - (start.y >> 6)
        let step = Point(x: dx.signum(), y: dy.signum()) * 64
        var hits: [Target] = []
        for distance in 0...max(abs(dx), abs(dy)) {
            guard let tile = (start + step * distance).tile else { return hits + [.solid] }
            for target in occupants(tile, mask) where target != ignoring.map(Target.thing) {
                if target == .solid || target == .player { return hits + [target] }
                if case .thing(let index) = target, things[index].type == Kind.scenery || things[index].type == Kind.fence {
                    // Fences and other scenery only block at their edge of the tile.
                    if crosses(things[index], start, end) { return hits + [target] }
                    continue
                }
                hits.append(target)
                if hits.count == 8 { return hits }
            }
        }
        return hits
    }

    private func crosses(_ fence: Thing, _ start: Point, _ end: Point) -> Bool {
        func between(_ a: Int, _ edge: Int, _ b: Int) -> Bool { a <= edge && b > edge || a >= edge && b < edge }
        guard fence.info.has(0x20000) else { return false }
        if fence.info.has(0x180000) { return between(start.y, fence.y, end.y) }
        return fence.info.has(0x600000) && between(start.x, fence.x, end.x)
    }

    /// The first thing in front of the player within three tiles.
    var facingName: String? {
        trace(here, here + ahead * 3, Mask.facing).first { !underfoot($0) }.flatMap(definition)?.name
    }

    func underfoot(_ target: Target) -> Bool {
        guard case .thing(let index) = target, type(target) != Kind.scenery else { return false }
        return things[index].position.tile == player.tile
    }

    func clearEffects() {
        clearFlashes()
        effects.removeAll()
        particles.removeAll()
        motion = Motion()
    }

    /// Clears everything but effects and particles, which end by themselves.
    func clearFlashes() {
        fired = false
        hurt = false
        actorFrame.removeAll()
        shake = false
    }

    func effect(_ id: Int, tile: Int) {
        if (0..<1024).contains(tile) { effect(id, at: .center(tile)) }
    }

    func effect(_ id: Int, at spot: Point, glows: Bool = false, delay: Int = 0) {
        let sprites = [0, 180, 183, 0, 181, 182, 184, 185, 186, 187, 188, 189, 190, 191]
        guard sprites.indices.contains(id), sprites[id] > 0 else { return }
        effects.append(Effect(thing: Thing(x: spot.x, y: spot.y, info: sprites[id]), start: clock() + delay, glows: glows))
        if id == 1 || id == 4 { shake = true }
        if id == 1 { play(5061) }
        if id == 2 { play(5066) }
    }
}
