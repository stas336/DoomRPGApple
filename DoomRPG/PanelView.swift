import SwiftUI

/// Whatever covers the game: death, prompts, stores, items, and the pause menu.
struct PanelView: View {
    @ObservedObject var console: Console
    let game: Game
    private var player: Player { game.player }
    @State private var purchase: Int?
    @State private var item: Int?

    var body: some View {
        VStack(spacing: 14) {
            if !player.alive {
                death
            } else if let prompt = game.session.prompt {
                if let store = prompt.shop { self.store(Game.prices[store]) } else { text(of: prompt) }
                HStack {
                    if prompt.canGoBack { Button("Back") { console.respond(cancel: true) } }
                    if purchase == nil {
                        Button(prompt.shop == nil ? "Continue" : "Leave") { console.respond() }
                    }
                }
            } else if console.panel == .items {
                if let item {
                    confirm("Use \(Game.itemNames[item])?", "Use", $item) {
                        console.panel = nil
                        game.useItem(item)
                    }
                } else {
                    inventory
                    Button("Back") { console.panel = nil }
                }
            } else if console.panel == .debug {
                DebugView(console: console, game: game)
            } else {
                pause
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: console.panel) { item = nil }
        .onChange(of: game.session.prompt?.shop) { purchase = nil }
    }

    private func row(_ name: String, _ value: String, checked: Bool = false) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value)
            if checked { Image(systemName: "checkmark") }
        }
    }

    private var notes: some View {
        ForEach(player.notes.indices, id: \.self) { Text(player.notes[$0].multiline) }
    }

    /// Asks before acting on a choice, and clears it either way.
    @ViewBuilder
    private func confirm(_ question: String, _ label: String, _ choice: Binding<Int?>,
                         _ action: @escaping () -> Void) -> some View {
        Text(question)
        Button(label) {
            choice.wrappedValue = nil
            console.perform(action)
        }
        Button("Cancel") { choice.wrappedValue = nil }
    }

    @ViewBuilder private var death: some View {
        Text("You died").font(.title)
        Button("Load save") { console.start(resume: true) }.disabled(!console.canResume)
        Button("Retry sector") { console.perform { game.retry(atJunction: false) } }
        if game.world.id != 1 { Button("Go to Junction") { console.perform { game.retry(atJunction: true) } } }
        Button("Main menu") { console.quit() }
    }

    @ViewBuilder private func store(_ prices: [Int]) -> some View {
        Text("Credits \(player.credits)")
        if let purchase {
            confirm("Buy \(Game.products[purchase].name) for \(prices[purchase]) credits?", "Buy", $purchase) {
                game.buy(purchase, price: prices[purchase])
            }
        } else {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(prices.indices.filter { prices[$0] > 0 }, id: \.self) { index in
                        Button { purchase = index } label: { row(Game.products[index].name, "\(prices[index])") }
                            .disabled(!game.canBuy(index, price: prices[index]))
                    }
                }
            }
        }
    }

    @ViewBuilder private func text(of prompt: Prompt) -> some View {
        ScrollView {
            Text(prompt.text.multiline).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 240)
        if prompt.password != nil {
            TextField("Password", text: $console.password).textFieldStyle(.roundedBorder)
        }
    }

    private var inventory: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("Credits \(player.credits)")
                let keys = Game.keyNames.indices.filter { player.keys.has(1 << $0) }.map { Game.keyNames[$0] }
                if !keys.isEmpty { Text("Keys  " + keys.joined(separator: ", ")) }
                ForEach((0..<12).filter { player.has($0) }, id: \.self) { id in
                    let weapon = Weapon.all[id]
                    Button {
                        console.panel = nil
                        console.perform { game.player.weapon = id }
                    } label: {
                        row(weapon.name, id == 0 ? "--" : "\(player.ammo[weapon.ammo])", checked: id == player.weapon)
                    }
                }
                ForEach(Game.itemNames.indices, id: \.self) { index in
                    Button("\(Game.itemNames[index]) × \(player.items[index])") { item = index }
                        .disabled(player.items[index] == 0)
                }
                if !player.notes.isEmpty { DisclosureGroup("Notebook") { notes } }
            }
        }
    }

    @ViewBuilder private var pause: some View {
        Text("Paused").font(.title)
        Button("Resume") { console.panel = nil }
        SoundButton(console: console)
        Button("Save and quit") {
            console.persist()
            if console.error == nil { console.quit() }
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Strength \(player.stats.strength)   Defense \(player.stats.defense)")
                Text("Accuracy \(player.stats.accuracy)   Agility \(player.stats.agility)")
                if game.world.id != 2 { Text("|This Sector|\(game.sectorStats)".multiline) }
                Text("|Overall|\(game.overallStats)|".multiline)
                notes
            }
        }
        .frame(maxHeight: 150)
        TextField("Cheat code", text: $console.code)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 140)
            .onChange(of: console.code) { console.enterCode() }
    }
}
