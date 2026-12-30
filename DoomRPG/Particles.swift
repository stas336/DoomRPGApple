import Foundation

/// An animated sprite, such as an explosion. It reads like the thing it draws.
@dynamicMemberLookup
struct Effect {
    let thing: Thing
    let start: Int
    let glows: Bool

    subscript<Value>(dynamicMember key: KeyPath<Thing, Value>) -> Value { thing[keyPath: key] }

    /// The frame at a time, or nil once the effect is over.
    func frame(at time: Int) -> Int? {
        let age = max(0, time - start)
        // The Archvile's fire flickers faster and burns longer.
        if thing.id == 187 { return age < 750 ? age / 10 % 3 : nil }
        return age < Renderer.effectTime ? age / 150 : nil
    }
}

/// One particle in screen units: 128 across, with the origin at the center of the view.
struct Particle {
    let x, y, speedX, speedY, gravity, size, floor: Double
    /// A piece of the body instead of a drop.
    let gib: Int?
    let color: UInt32
    let converges: Bool
    let start: Int

    /// The position at a time, or nil once the particle is gone.
    func position(at time: Int) -> (x: Double, y: Double)? {
        let t = Double(time - start) / 1000
        let spot = (x: x + speedX * t, y: y + speedY * t + gravity * t * t / 2)
        if converges { return t < 0.4 && max(abs(spot.x), abs(spot.y - 15)) > 6 ? spot : nil }
        return abs(spot.x) < 64 + size && spot.y > -48 - size && spot.y < floor ? spot : nil
    }
}

struct Burst {
    let x, y, speedX, speedY: ClosedRange<Double>
    let gravity: Double
    var count = 15
    var sharedStart = false
    var converges = false

    static let blood = Burst(x: -6...6, y: -9...11, speedX: -150...100, speedY: -160 ... -60, gravity: 10)
    static let gore = Burst(x: -6...6, y: -9...11, speedX: -150...100, speedY: -175 ... -75, gravity: 10)
    static let debris = Burst(x: -6...6, y: 9...10, speedX: -75...75, speedY: -150 ... -75, gravity: 12,
                              sharedStart: true)
    static let dog = Burst(x: 10...30, y: 15...35, speedX: -150...75, speedY: -100 ... -50, gravity: 8)
    static let capture = Burst(x: -44...44, y: -44...44, speedX: 0...0, speedY: 0...0, gravity: 0,
                               count: 45, converges: true)
    static let fire = Burst(x: -16...16, y: -9...11, speedX: -85...85, speedY: -160 ... -100, gravity: 1)
    static let door = Burst(x: -6...6, y: -6...6, speedX: -150...100, speedY: -200 ... -100, gravity: 10)
}

extension Game {
    /// Throws particles from something 1...4 tiles away.
    func spray(_ burst: Burst, _ color: Int, distance: Int = 1, count: Int? = nil, gibs: Bool = false) {
        guard distance <= 4 else { return }
        let scale = distance < 2 ? 1 : pow(0.68, Double(distance))
        let total = Int((Double(count ?? burst.count) * scale).rounded())
        guard total > 0 else { return }
        let start = (Double.random(in: burst.x), Double.random(in: burst.y))
        let firstGib = Int.random(in: 0...5)
        for index in 0..<min(total + (gibs ? 5 : 0), 64 - particles.count) {
            let (x, y) = burst.sharedStart ? start : (Double.random(in: burst.x), Double.random(in: burst.y))
            let gib = gibs && index < 5 ? (firstGib + index) % 6 : nil
            particles.append(Particle(
                x: x * scale, y: y * scale,
                speedX: burst.converges ? -x * 2.5 : Double.random(in: burst.speedX) * scale,
                speedY: burst.converges ? (15 - y) * 2.5 : Double.random(in: burst.speedY) * scale,
                gravity: burst.gravity * scale * 10000 / 256,
                size: gib == nil ? max(1, (Double(Int.random(in: 1...4)) * scale).rounded()) : 16,
                floor: [2: 16, 3: 10, 4: 8][distance] ?? 48,
                gib: gib, color: UInt32(color), converges: burst.converges, start: clock()))
        }
    }

    /// Sprays blood according to the share of health lost. Killing blows up close tear the body apart.
    func bleed(_ index: Int, _ hit: Hit, distance: Int) {
        guard let stats = things[index].stats, let definition = things[index].definition else { return }
        if player.weapon == Weapon.extinguisher {
            if definition.subtype == Species.lostSoul { spray(.fire, 0xcccccc, distance: distance) }
            return
        }
        let total = stats.maxHealth + (stats.armor > 0 ? stats.maxArmor : 0)
        let remaining = stats.health + stats.armor - hit.total
        if remaining > 0 { actorFrame[index] = 6 }
        let gibs = tears(index, hit, distance: distance)
        if gibs { things[index].hidden = true }
        let color: Int
        switch (definition.subtype, definition.parameter) {
        case (Species.cacodemon, 467): color = 0x0000bb
        case (Species.baron, 467): color = 0x00c000
        default: color = 0xbb0000
        }
        let count = Double(hit.total * 48 * (remaining <= 0 ? 2 : 1)) / Double(max(1, total))
        spray(gibs ? .gore : .blood, color, distance: distance, count: max(1, Int(count.rounded())), gibs: gibs)
    }
}
