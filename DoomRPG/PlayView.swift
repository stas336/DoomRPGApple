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
                        Text(game.world.name).lineLimit(1)
                        Spacer()
                        Text("LV \(player.level)  \(player.experience)/\(player.nextLevel) XP")
                    }
                    .foregroundStyle(.secondary)
                    ZStack {
                        if console.map {
                            automap
                        } else if let frame = console.frame {
                            Image(decorative: frame, scale: 1)
                                .resizable().interpolation(.none)
                                .offset(x: game.shake ? 3 : 0, y: game.shake ? -2 : 0)
                                .overlay(Color.red.opacity(game.hurt ? 0.35 : player.berserk > 0 ? 0.14 : 0))
                        }
                        if !game.session.message.isEmpty && !console.map {
                            Text(game.session.message)
                                .padding(6).background(.black.opacity(0.82))
                                .frame(maxHeight: .infinity, alignment: .top)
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
                if player.stats.health == 0 || console.inventory || console.menu || game.session.prompt != nil {
                    ZStack {
                        Color.black.opacity(0.78).ignoresSafeArea()
                        panel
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

    var controls: some View {
        VStack(spacing: 4) {
            HStack {
                Button("Menu") { console.menu = true }
                Button("Map") { console.map.toggle() }
                Button("Items") { console.inventory = true }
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
                    .disabled(console.map)
                button("arrow.turn.up.right", "Turn right", .right)
            }
            HStack {
                button("chevron.left", "Previous weapon", .previous)
                button("arrow.down", "Backward", .backward)
                button("chevron.right", "Next weapon", .next)
            }
            Button("Pass turn") { console.move(.wait) }.disabled(console.map)
        }
    }

    func button(_ icon: String, _ label: String, _ action: Action) -> some View {
        Button { console.move(action) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 34)
        }
        .accessibilityLabel(label)
        .disabled(console.map)
    }

    var automap: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / 32
            let origin = (size.width - unit * 32) / 2
            func cell(_ tile: Int) -> CGRect {
                CGRect(x: origin + CGFloat(tile % 32) * unit, y: CGFloat(tile / 32) * unit,
                       width: unit, height: unit)
            }
            for tile in game.world.visited {
                let color: Color = game.blocked(tile) ? .gray : .init(white: 0.2)
                context.fill(Path(cell(tile)), with: .color(color))
            }
            for thing in game.world.things where !thing.dead && !thing.hidden && game.world.visited.contains(thing.tile) {
                let color: Color = thing.stats != nil ? .red : .yellow
                context.fill(Path(ellipseIn: cell(thing.tile).insetBy(dx: 2, dy: 2)), with: .color(color))
            }
            let rect = cell(player.tile)
            let angle = -Double(player.direction) * .pi / 2
            var arrow = Path()
            arrow.move(to: CGPoint(x: unit / 2, y: 0))
            arrow.addLine(to: CGPoint(x: -unit / 2, y: unit / 2))
            arrow.addLine(to: CGPoint(x: -unit / 2, y: -unit / 2))
            arrow.closeSubpath()
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: .radians(angle))
            context.fill(arrow, with: .color(.green))
        }
    }

    let itemNames = ["Small medkit", "Large medkit", "Soul Sphere", "Berserker", "Dog collar"]
    let products = ["Small medkit", "Large medkit", "Soul Sphere", "Berserker", "10 halon cans",
                    "10 bullets", "10 shells", "3 rockets", "10 cells", "+1 Accuracy", "+1 Agility",
                    "+1 Strength", "+1 Defense"]

    @ViewBuilder var panel: some View {
        VStack(spacing: 14) {
            if player.stats.health == 0 {
                Text("You died").font(.title)
                Button("Load save") { console.start(resume: true) }.disabled(!console.canResume)
                Button("Main menu") { console.game = nil }
            } else if let prompt = game.session.prompt {
                if let store = prompt.shop {
                    Text("Credits \(player.credits)")
                    ScrollView {
                        ForEach(products.indices, id: \.self) { index in
                            let price = Game.prices[store][index]
                            if price > 0 {
                                Button {
                                    game.buy(index, price: price)
                                    console.refresh()
                                } label: {
                                    HStack {
                                        Text(products[index])
                                        Spacer()
                                        Text("\(price)")
                                    }
                                }
                                .disabled(player.credits < price)
                            }
                        }
                    }
                } else {
                    ScrollView {
                        Text(prompt.text.replacingOccurrences(of: "|", with: "\n"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 240)
                    if prompt.password != nil {
                        TextField("Password", text: $console.password).textFieldStyle(.roundedBorder)
                    }
                }
                Button(prompt.shop == nil ? "Continue" : "Leave") {
                    game.respond(console.password)
                    console.password = ""
                    console.refresh()
                }
            } else if console.inventory {
                Text("Credits \(player.credits)")
                let keys = ["Green", "Yellow", "Blue", "Red"].enumerated().compactMap {
                    player.keys & (1 << $0.offset) != 0 ? $0.element : nil
                }
                if !keys.isEmpty { Text("Keys  " + keys.joined(separator: ", ")) }
                ForEach(itemNames.indices, id: \.self) { index in
                    Button("\(itemNames[index]) × \(player.items[index])") {
                        console.inventory = false
                        game.useItem(index)
                        console.refresh()
                    }.disabled(player.items[index] == 0)
                }
                Button("Back") { console.inventory = false }
            } else {
                Text("Paused").font(.title)
                Button("Resume") { console.menu = false }
                Button(console.sound ? "Mute" : "Enable sound") { console.sound.toggle() }
                Button("Save and quit") {
                    console.persist()
                    if console.error == nil { console.game = nil }
                }
                ScrollView {
                    Text("Strength \(player.stats.strength)   Defense \(player.stats.defense)")
                    Text("Accuracy \(player.stats.accuracy)   Agility \(player.stats.agility)")
                    ForEach(player.notes.indices, id: \.self) { index in
                        Text(player.notes[index].replacingOccurrences(of: "|", with: "\n"))
                    }
                }.frame(maxHeight: 150)
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
