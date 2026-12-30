import SwiftUI

/// The original debug menu, opened with a code in the pause menu.
struct DebugView: View {
    enum Page: String, CaseIterable { case cheats = "Cheats", maps = "Change Map", stats = "Stats", developer = "Developer" }

    @ObservedObject var console: Console
    let game: Game
    @State private var page: Page?

    var body: some View {
        Text(page?.rawValue ?? "Debug").font(.title)
        ScrollView {
            VStack(spacing: 10) {
                switch page {
                case nil: ForEach(Page.allCases, id: \.self) { page in Button(page.rawValue) { self.page = page } }
                case .cheats: cheats
                case .maps:
                    ForEach(Game.maps, id: \.1) { map in
                        Button(map.0) { close { game.warp(map.1) } }
                    }
                case .stats:
                    let tile = game.player.tile
                    Text("Pos: \(tile % 32) \(tile / 32)")
                    Text("Memory: \(Self.memory / 1024)K")
                case .developer: developer
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: 260)
        Button("Back") { if page == nil { console.panel = .pause } else { page = nil } }
    }

    @ViewBuilder private var cheats: some View {
        toggle("Noclip", \.noclip)
        toggle("Disable AI", \.aiOff)
        Button("Give all") { console.perform(game.giveAll) }
        Button("Give ammo") { console.perform { game.giveAmmo() } }
        toggle("God mode", \.god)
        Button("Level up: \(game.player.level)") { console.perform(game.giveLevel) }
        Button("Give map") { console.perform(game.revealMap) }
    }

    @ViewBuilder private var developer: some View {
        toggle("r_speeds", \.speeds)
        toggle("r_skipStretch", \.skipStretch)
        toggle("r_skipLines", \.skipLines)
        toggle("r_skipSprites", \.skipSprites)
        toggle("r_onlyRender", \.onlyRender)
        Button("Benchmark") { close { console.startBenchmark() } }
        ForEach(Game.prices.indices, id: \.self) { store in
            Button("Store\(store)") { close { game.ask("Store", shop: store) } }
        }
        Button("Force Error") { console.error = "Menu.select: Forced!" }
    }

    private func toggle(_ name: String, _ option: WritableKeyPath<Debug, Bool>) -> some View {
        Toggle(name, isOn: Binding(get: { game.debug[keyPath: option] }, set: { value in
            console.perform { game.debug[keyPath: option] = value }
        }))
    }

    private func close(_ action: () -> Void) {
        console.panel = nil
        console.perform(action)
    }

    /// Bytes of memory used by the app.
    private static var memory: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
