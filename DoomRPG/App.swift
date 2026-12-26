import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import ImageIO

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
    @Published var game: Game?
    @Published var frame: CGImage?
    @Published var error: String?
    @Published var menu = false
    @Published var map = false
    @Published var inventory = false
    @Published var logo: CGImage?
    @Published var canResume = false
    @Published var importing = false
    @Published var confirmRestart = false
    @Published var password = ""
    @Published var sound = true
    private var resources: Resources?
    private var player: AVAudioPlayer?
    private var animation: Task<Void, Never>?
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
            logo = nil
            if let bytes = try? pack.archive.read("j.bmp"),
               let source = CGImageSourceCreateWithData(Data(bytes) as CFData, nil) {
                logo = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    var ready: Bool { resources != nil }

    func start(resume: Bool) {
        guard let resources, let saveURL else { return }
        do {
            let saved = resume ? try JSONDecoder().decode(Session.self, from: Data(contentsOf: saveURL)) : nil
            let game = try Game(resources: resources, saved: saved)
            game.play = { [weak self] id in
                guard let self, self.sound, let data = try? resources.archive.read("\(id).wav") else { return }
                self.player = try? AVAudioPlayer(data: Data(data))
                self.player?.play()
            }
            self.game = game
            menu = false
            inventory = false
            map = false
            refresh()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func persist() {
        guard let game, let saveURL, game.player.stats.health > 0 else { return }
        do {
            try JSONEncoder().encode(game.session).write(to: saveURL, options: .atomic)
            canResume = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    func refresh() {
        guard let game else { return }
        animation?.cancel()
        draw(game)
        persist()
        if game.session.delay > 0 {
            animation = Task {
                try? await Task.sleep(for: .milliseconds(game.session.delay))
                guard !Task.isCancelled, self.game === game else { return }
                game.session.delay = 0
                game.runScripts()
                refresh()
            }
        } else if game.fired || game.hurt || !game.actorFrame.isEmpty || !game.effects.isEmpty ||
                    game.particles != nil || game.shake {
            animation = Task {
                for frame in 1...3 {
                    try? await Task.sleep(for: .milliseconds(140))
                    guard !Task.isCancelled, self.game === game else { return }
                    if frame == 3 || game.effects.isEmpty { game.clearEffects() }
                    draw(game, frame: frame)
                    if game.effects.isEmpty { break }
                }
            }
        }
    }

    private func draw(_ game: Game, frame: Int = 0) {
        var renderer = Renderer(game, frame: frame)
        self.frame = renderer.render()
    }

    func move(_ action: Action) {
        guard let game, !menu, !inventory, !map, game.session.delay == 0 else { return }
        game.act(action)
        refresh()
    }

    func back() {
        if inventory { inventory = false }
        else if map { map = false }
        else { menu.toggle() }
    }

    func key(_ press: KeyPress) -> KeyPress.Result {
        guard let game else { return .ignored }
        if game.session.prompt != nil {
            if press.key == .return, game.session.prompt?.password == nil {
                game.respond()
                refresh()
                return .handled
            }
            return .ignored
        }
        if press.key == .escape { back(); return .handled }
        guard !menu, !inventory else { return .ignored }
        if press.key == .tab { map.toggle(); return .handled }
        guard !map else { return .ignored }
        switch press.key {
        case .upArrow: move(.forward)
        case .downArrow: move(.backward)
        case .leftArrow: move(.left)
        case .rightArrow: move(.right)
        case .return, .space: move(.use)
        default:
            switch press.characters.lowercased() {
            case "a": move(.strafeLeft)
            case "d": move(.strafeRight)
            case "c": move(.wait)
            case "z": move(.next)
            case "x": move(.previous)
            case "i": inventory = true
            default: return .ignored
            }
        }
        return .handled
    }
}

struct ContentView: View {
    @StateObject private var console = Console()
    @Environment(\.scenePhase) private var phase
    @FocusState private var active: Bool

    var body: some View {
        ZStack {
            Color(red: 0.065, green: 0.07, blue: 0.08).ignoresSafeArea()
            if let game = console.game {
                PlayView(console: console, game: game)
            } else {
                VStack(spacing: 18) {
                    if let logo = console.logo {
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
                            if console.canResume { console.confirmRestart = true }
                            else { console.start(resume: false) }
                        }
                    } else {
                        Text("Select your DoomRPG.zip game data archive.")
                            .multilineTextAlignment(.center)
                    }
                    Button("Import DoomRPG.zip") { console.importing = true }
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
        .onChange(of: phase) { if phase != .active { console.persist() } }
        .fileImporter(isPresented: $console.importing, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): console.load(url)
            case .failure(let error): console.error = error.localizedDescription
            }
        }
        .alert("Replace the current save?", isPresented: $console.confirmRestart) {
            Button("Cancel", role: .cancel) {}
            Button("New Game", role: .destructive) { console.start(resume: false) }
        }
    }
}
