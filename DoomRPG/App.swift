import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

@main
struct DoomRPGApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
            #if os(macOS)
                .frame(minWidth: 460, minHeight: 420)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 600, height: 800)
        #endif
    }
}

@MainActor
final class Console: ObservableObject {
    @Published var game: Game? { didSet { updateMusic() } }
    @Published var frame: CGImage?
    @Published var error: String?
    enum Panel { case pause, debug, items }
    @Published var panel: Panel? { didSet { if panel == nil { code = "" } else { finish() } } }
    @Published var map = false { didSet { if map { finish() } } }
    @Published var code = ""
    @Published private(set) var cinema: Cinema?
    @Published private(set) var timing: String?
    @Published var canResume = false
    @Published var password = ""
    @Published var sound = UserDefaults.standard.object(forKey: "sound") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(sound, forKey: "sound")
            updateMusic()
        }
    }
    var active = true { didSet { updateMusic() } }
    private var resources: Resources?
    private var pictures: [String: CGImage] = [:]
    private let music = Music()
    private var players: [AVAudioPlayer] = []
    private var animation: Task<Void, Never>?
    private let clock = ContinuousClock()
    private let launch = ContinuousClock.now
    private var lastTick = ContinuousClock.now
    /// The movement on screen. The rest of the turn waits for it.
    private var motion = Motion()
    private var motionStart = ContinuousClock.now
    private var flashStart = ContinuousClock.now
    private var delayStart: ContinuousClock.Instant?
    /// The name of whatever is in front of the player.
    private(set) var facing: String?
    private var benchmark: (frames: Int, time: Duration)?
    private var saveURL: URL?
    private let folder = URL.applicationSupportDirectory.appending(path: "DoomRPG")
    private var archiveURL: URL { folder.appending(path: "DoomRPG.zip") }

    func load(_ file: URL? = nil) {
        guard file != nil || resources == nil else { return }
        let source = file ?? (FileManager.default.fileExists(atPath: archiveURL.path)
                              ? archiveURL : Bundle.main.url(forResource: "DoomRPG", withExtension: "zip"))
        guard let source else { return }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: source)
            let pack = try Resources(data: data)
            _ = try pack.level("intro.bsp")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if file != nil {
                try data.write(to: archiveURL, options: .atomic)
            }
            let key = data.withUnsafeBytes { bytes in
                bytes.reduce(UInt64(0)) { ($0 &* 31) &+ UInt64($1) }
            }
            let url = folder.appending(path: "\(key).json")
            saveURL = url
            canResume = FileManager.default.fileExists(atPath: url.path)
            resources = pack
            pictures = [:]
            updateMusic()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    var ready: Bool { resources != nil }

    func picture(_ file: String) -> CGImage? {
        if pictures[file] == nil { pictures[file] = resources?.picture(file)?.image }
        return pictures[file]
    }

    private func updateMusic() {
        let theme = game == nil ? 5040 : cinema?.music ?? game?.session.prompt?.music
        music.play(sound && active && ready ? theme : nil, from: resources?.archive)
    }

    func start(resume: Bool) {
        guard let resources, let saveURL else { return }
        do {
            let saved = resume ? try JSONDecoder().decode(Session.self, from: Data(contentsOf: saveURL)) : nil
            let game = try Game(resources: resources, saved: saved)
            if resume, let deaths = self.game?.session.deaths { game.session.deaths = max(deaths, game.session.deaths) }
            game.play = { [weak self] id in
                guard let self, self.sound, let data = try? resources.archive.read("\(id).wav"),
                      let player = try? AVAudioPlayer(data: Data(data)) else { return }
                self.players.removeAll { !$0.isPlaying }
                self.players.append(player)
                player.play()
            }
            game.clock = { [launch, clock] in Int((clock.now - launch) / .milliseconds(1)) }
            game.paced = true
            motion = Motion()
            delayStart = nil
            cinema = nil
            self.game = game
            panel = nil
            map = false
            lastTick = clock.now
            refresh()
            animate(game)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func persist() {
        guard let game, let saveURL, game.player.alive else { return }
        do {
            try JSONEncoder().encode(game.session).write(to: saveURL, options: .atomic)
            canResume = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Shows the result of an action, and saves it once nothing moves.
    func refresh() {
        finish()
        show()
    }

    /// Does something to the game right away and shows the result.
    func perform(_ action: () -> Void) {
        action()
        refresh()
    }

    /// Skips the movement on screen. Returns whether something hurt the player or a monster attacked.
    @discardableResult
    private func finish() -> Bool {
        guard let game, motion.duration > 0 else { return false }
        let cues = motion.cues
        motion = Motion()
        game.clearEffects()
        cues.forEach { $0.run(game) }
        game.finish()
        show()
        return game.hurt || !game.actorFrame.isEmpty
    }

    /// Finishes the turn so that the save is complete.
    func suspend() {
        finish()
        persist()
    }

    /// Goes on with the turn after a movement.
    private func proceed(_ game: Game) {
        if motion.volley != nil { game.clearFlashes() }
        motion = Motion()
        game.settle()
        facing = game.facingName
        show()
    }

    private func show() {
        guard let game else { return }
        func closeMap() {
            let fighting = game.motion.volley != nil || game.fired || game.hurt || !game.actorFrame.isEmpty
            if fighting || game.session.prompt != nil || game.session.scene != nil { map = false }
        }
        closeMap()
        // The map shows no movement.
        if map || game.session.scene != nil {
            game.finish()
            closeMap()
        }
        motion = game.motion
        game.motion = Motion()
        motionStart = clock.now
        flashStart = clock.now
        delayStart = game.session.delay > 0 ? delayStart ?? clock.now : nil
        let moving = motion.duration > 0
        if moving { animate(game) } else { facing = game.facingName }
        if let scene = game.session.scene {
            if cinema == nil { cinema = Cinema(scene, game: game) }
        } else {
            cinema = nil
            draw(game)
        }
        updateMusic()
        if !moving { persist() }
    }

    func quit() {
        cinema = nil
        benchmark = nil
        timing = nil
        game = nil
    }

    func tapCinema() {
        cinema?.tap()
        updateCinema(0)
    }

    private func updateCinema(_ elapsed: Int) {
        guard let cinema else { return }
        objectWillChange.send()
        cinema.update(elapsed)
        if cinema.page == nil {
            self.cinema = nil
            game?.finishScene()
            refresh()
        } else {
            updateMusic()
        }
    }

    /// Checks the digits typed in the pause menu against the original codes.
    func enterCode() {
        guard let game else { return }
        let codes: [(String, () -> Void)] = [
            ("3666", { self.panel = .debug }),
            ("3366", { self.panel = nil; self.startBenchmark() }),
            ("43629", { game.giveHealth() }),
            ("4332", { game.giveWeapons(); game.giveAmmo(99); game.say("Weapons & Ammo!") })
        ]
        guard let match = codes.first(where: { code.hasSuffix($0.0) }) else { return }
        code = ""
        perform(match.1)
    }

    /// Spins the camera and measures the renderer until the next action.
    func startBenchmark() { benchmark = (0, .zero) }

    private func milliseconds(since start: ContinuousClock.Instant) -> Int {
        Int((clock.now - start) / .milliseconds(1))
    }

    /// The task only holds on to the console and the game while it draws, so closing the window frees them.
    private func animate(_ game: Game) {
        animation?.cancel()
        animation = Task { [weak self, weak game] in
            while let delay = self?.frameTime {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, let game, self.game === game else { return }
                tick(game)
            }
        }
    }

    private var frameTime: Int {
        let smooth = cinema != nil || benchmark != nil || game?.particles.isEmpty == false
        return motion.duration > 0 ? 16 : smooth ? 33 : 100
    }

    private func tick(_ game: Game) {
        let step = milliseconds(since: lastTick)
        lastTick = clock.now
        guard active else { return }
        if cinema != nil { return updateCinema(step) }
        if game.player.alive { game.session.record.time += step }
        guard panel == nil else { return }
        if benchmark == nil && !map { game.idle(step) }
        if motion.duration > 0 {
            let moved = milliseconds(since: motionStart)
            while let cue = motion.cues.first, cue.time <= moved {
                motion.cues.removeFirst()
                cue.run(game)
                flashStart = clock.now
            }
            if moved >= motion.duration && (!motion.lingers || game.particles.isEmpty) { return proceed(game) }
        } else if let delayStart, milliseconds(since: delayStart) >= game.session.delay {
            self.delayStart = nil
            game.session.delay = 0
            game.clearEffects()
            game.resume()
            return refresh()
        }
        if map { return }
        let now = game.clock()
        if milliseconds(since: flashStart) >= Renderer.effectTime { game.clearFlashes() }
        game.particles.removeAll { $0.position(at: now) == nil }
        game.effects.removeAll { $0.frame(at: now) == nil }
        draw(game)
    }

    private func draw(_ game: Game) {
        let start = clock.now
        let angle = benchmark.map { Double($0.frames % 64) * .pi / 32 }
        var renderer = Renderer(game, time: milliseconds(since: launch), elapsed: game.clock(),
                                motion: motion, moved: milliseconds(since: motionStart), angle: angle)
        frame = renderer.render()
        let duration = clock.now - start
        func format(_ time: Duration) -> String { String(format: "%.2f ms", time / .milliseconds(1)) }
        if var total = benchmark {
            total.frames += 1
            total.time += duration
            benchmark = total
            timing = "Render Avg: \(format(total.time / total.frames))"
        } else {
            timing = game.debug.speeds ? format(duration) : nil
        }
    }

    func respond(cancel: Bool = false) {
        finish()
        game?.respond(password, cancel: cancel)
        password = ""
        refresh()
    }

    func move(_ action: Action) {
        benchmark = nil
        // A shot has to land, but what follows can be skipped.
        if motion.shot && milliseconds(since: motionStart) < motion.duration { return }
        // Acting early skips the movement, unless that reveals an attack.
        guard let game, panel == nil, !finish(), game.session.delay == 0 else { return }
        perform { game.act(action, onMap: map) }
    }

    func back() {
        if panel != nil { panel = nil }
        else if map { map = false }
        else { panel = .pause }
    }

    private static let keys: [Character: Action] = [
        KeyEquivalent.upArrow.character: .forward, KeyEquivalent.downArrow.character: .backward,
        KeyEquivalent.leftArrow.character: .left, KeyEquivalent.rightArrow.character: .right,
        KeyEquivalent.return.character: .use, KeyEquivalent.space.character: .use,
        "a": .strafeLeft, "d": .strafeRight, "c": .wait, "z": .next, "x": .previous
    ]

    func key(_ press: KeyPress) -> KeyPress.Result {
        guard let game else { return .ignored }
        if cinema != nil {
            guard press.key == .return || press.key == .space else { return .ignored }
            tapCinema()
            return .handled
        }
        if let prompt = game.session.prompt {
            if press.key == .escape && prompt.canGoBack {
                respond(cancel: true)
                return .handled
            }
            if press.key == .return, prompt.password == nil {
                respond()
                return .handled
            }
            return .ignored
        }
        if press.key == .escape { back(); return .handled }
        if panel == .pause, let digit = press.characters.first, "0"..."9" ~= digit {
            code.append(digit)
            enterCode()
            return .handled
        }
        guard panel == nil else { return .ignored }
        let typed = press.characters.lowercased().first
        if let action = Self.keys[press.key.character] ?? typed.flatMap({ Self.keys[$0] }) {
            move(action)
            return .handled
        }
        if press.key == .tab { map.toggle() }
        else if typed == "i" { panel = .items }
        else { return .ignored }
        return .handled
    }
}

struct SoundButton: View {
    @ObservedObject var console: Console
    var body: some View { Button(console.sound ? "Mute" : "Enable sound") { console.sound.toggle() } }
}

struct ContentView: View {
    @StateObject private var console = Console()
    @Environment(\.scenePhase) private var phase
    @FocusState private var active: Bool
    @State private var importing = false
    @State private var confirming = false

    var body: some View {
        ZStack {
            Color(red: 0.065, green: 0.07, blue: 0.08).ignoresSafeArea()
            if let cinema = console.cinema {
                CinemaView(console: console, cinema: cinema)
            } else if let game = console.game {
                PlayView(console: console, game: game)
            } else {
                VStack(spacing: 18) {
                    if let logo = console.picture("j.bmp") {
                        Image(decorative: logo, scale: 1).interpolation(.none)
                            .resizable().scaledToFit().frame(maxHeight: 160)
                    } else {
                        Text("DOOM RPG").font(.system(size: 42, weight: .black, design: .monospaced))
                            .foregroundStyle(.orange)
                    }
                    if console.ready {
                        if console.canResume {
                            Button("Continue") { console.start(resume: true) }
                        }
                        Button("New Game") {
                            if console.canResume { confirming = true } else { console.start(resume: false) }
                        }
                    } else {
                        Text("Select your DoomRPG.zip game data archive.")
                            .multilineTextAlignment(.center)
                    }
                    Button("Import DoomRPG.zip") { importing = true }
                    SoundButton(console: console)
                    if let error = console.error { Text(error).foregroundStyle(.red) }
                }
                .frame(maxWidth: 380)
                .padding()
            }
        }
        .preferredColorScheme(.dark)
        .buttonStyle(.bordered)
        .tint(.orange)
        .focusable()
        .focusEffectDisabled()
        .focused($active)
        .onChange(of: console.game != nil) { active = console.game != nil }
        .onKeyPress { console.key($0) }
        .task { console.load() }
        .onChange(of: phase) {
            console.active = phase == .active
            if phase != .active { console.suspend() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): console.load(url)
            case .failure(let error): console.error = error.localizedDescription
            }
        }
        .alert("Replace the current save?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("New Game", role: .destructive) { console.start(resume: false) }
        }
    }
}
