import AVFoundation

/// Loops one of the game's MIDI themes with the bundled SoundFont.
@MainActor
final class Music {
    private var player: AVMIDIPlayer?
    private var theme: Int?

    func play(_ theme: Int?, from archive: Archive?) {
        guard theme != self.theme else { return }
        stop()
        self.theme = theme
        guard let theme, let data = try? archive?.read("\(theme).mid"),
              let bank = Bundle.main.url(forResource: "gm", withExtension: "sf2"),
              let player = try? AVMIDIPlayer(data: Data(data), soundBankURL: bank) else { return }
        self.player = player
        player.prepareToPlay()
        loop(player)
    }

    private func stop() {
        let old = player
        player = nil
        theme = nil
        old?.stop()
    }

    private func loop(_ player: AVMIDIPlayer) {
        player.currentPosition = 0
        player.play { [weak self, weak player] in
            Task { @MainActor in
                guard let self, let player, self.player === player else { return }
                self.loop(player)
            }
        }
    }
}
