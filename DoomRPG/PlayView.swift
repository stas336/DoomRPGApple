import SwiftUI

struct PlayView: View {
    @ObservedObject var console: Console
    let game: Game
    var player: Player { game.player }

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width > bounds.size.height
            let maxWidth = wide ? bounds.size.width - 210 : bounds.size.width
            let maxHeight = wide ? bounds.size.height : bounds.size.height - 185
            let size = max(120, min(maxWidth, (maxHeight - 78) * 4 / 3))
            let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
            layout {
                VStack(spacing: 5) {
                    HStack {
                        Text("\(game.world.name) · \(["E", "N", "W", "S"][player.direction])").lineLimit(1)
                        Spacer()
                        Text("LV \(player.level)  \(player.experience)/\(player.nextLevel) XP")
                    }
                    .foregroundStyle(.secondary)
                    ZStack {
                        if console.map {
                            Automap(console: console, game: game)
                        } else if let frame = console.frame {
                            Image(decorative: frame, scale: 1)
                                .resizable().interpolation(.none)
                                .offset(x: game.shake ? 3 : 0, y: game.shake ? -2 : 0)
                                .overlay(Color.red.opacity(game.hurt ? 0.35 : player.berserk > 0 ? 0.14 : 0))
                        }
                        if let message, !console.map || !game.session.message.isEmpty {
                            Text(message)
                                .padding(6).background(.black.opacity(0.82))
                                .frame(maxHeight: .infinity, alignment: .top)
                        }
                        if let timing = console.timing, !console.map {
                            Text(timing).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        }
                    }
                    .frame(width: size, height: size * 0.75)
                    .background(.black)
                    HStack {
                        Label("\(player.stats.health)", systemImage: "heart.fill").foregroundStyle(.red)
                        Label("\(player.stats.armor)", systemImage: "shield.fill").foregroundStyle(.cyan)
                        Spacer()
                        if player.weapons != 0 {
                            Text(player.current.name).lineLimit(1)
                            if player.current.cost > 0 || player.current.ammo == 5 {
                                Text("\(player.ammo[player.current.ammo])").foregroundStyle(.orange)
                            }
                        }
                    }
                    .font(.system(.body, design: .monospaced, weight: .bold))
                }
                .frame(width: size)
                controls.frame(width: wide ? 182 : min(400, maxWidth))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if !player.alive || console.panel != nil || game.session.prompt != nil {
                    ZStack {
                        Color.black.opacity(0.78).ignoresSafeArea()
                        PanelView(console: console, game: game)
                            .frame(maxWidth: 360, maxHeight: bounds.size.height - 16)
                            .padding(8)
                    }
                }
            }
        }
        .font(.system(.callout, design: .monospaced))
        .padding(8)
        .alert("Save error", isPresented: Binding(get: { console.error != nil }, set: {
            if !$0 { console.error = nil }
        })) {
            Button("OK") { console.error = nil }
        } message: { Text(console.error ?? "") }
    }

    private var message: String? {
        let session = game.session
        return [session.message, session.status, console.facing ?? ""].first { !$0.isEmpty }
    }

    var controls: some View {
        VStack(spacing: 4) {
            HStack {
                Button("Menu") { console.panel = .pause }
                Button("Map") { console.map.toggle() }
                Button("Items") { console.panel = .items }
            }
            .font(.caption)
            HStack {
                button("arrow.left", "Strafe left", .strafeLeft)
                button("arrow.up", "Forward", .forward)
                button("arrow.right", "Strafe right", .strafeRight)
            }
            HStack {
                button("arrow.turn.up.left", "Turn left", .left)
                Button { console.move(.use) } label: { Text("Use").frame(maxWidth: .infinity, minHeight: 34) }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(.black)
                button("arrow.turn.up.right", "Turn right", .right)
            }
            HStack {
                button("chevron.left", "Previous weapon", .previous)
                button("arrow.down", "Backward", .backward)
                button("chevron.right", "Next weapon", .next)
            }
            Button("Pass turn") { console.move(.wait) }
        }
    }

    func button(_ icon: String, _ label: String, _ action: Action) -> some View {
        Button { console.move(action) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 34)
        }
        .accessibilityLabel(label)
    }
}
