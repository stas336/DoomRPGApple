import SwiftUI

/// Draws story scenes on the original 128×128 screen.
struct CinemaView: View {
    @ObservedObject var console: Console
    let cinema: Cinema

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if case .cast(let cast) = cinema.page { parade(cast) } else { canvas }
            }
            .background(.black)
            .contentShape(Rectangle())
            .onTapGesture { console.tapCinema() }
            Button(label) { console.tapCinema() }.disabled(waiting)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var waiting: Bool {
        if case .credits = cinema.page { return cinema.time < Cinema.creditsTime }
        return false
    }

    private var label: String {
        switch cinema.page {
        case .flight, .cast: return "Skip"
        default: return "Continue"
        }
    }

    private func parade(_ cast: Cast) -> some View {
        ZStack(alignment: .bottom) {
            if cinema.time < Cast.opening {
                Color.white.scaleEffect(Double(cinema.time) / Double(Cast.opening))
            } else if let frame = cast.frame(cinema.time) {
                Image(decorative: frame, scale: 1).resizable().interpolation(.none)
                    .overlay(Color.black.opacity(1 - Double(cast.end - cinema.time) / 1500))
                Text(cast.name).font(.system(.title3, design: .monospaced)).padding(6)
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
    }

    private var canvas: some View {
        let pictures = Dictionary(uniqueKeysWithValues: ["c.bmp", "d.bmp", "e.bmp", "f.bmp"].map {
            ($0, console.picture($0))
        })
        return Canvas { context, size in
            context.scaleBy(x: size.width / 128, y: size.height / 128)
            let time = Double(cinema.time)
            func picture(_ name: String, _ x: Double, _ y: Double) {
                guard case let image?? = pictures[name] else { return }
                context.draw(Image(decorative: image, scale: 1).interpolation(.none),
                             in: CGRect(x: x, y: y, width: Double(image.width), height: Double(image.height)))
            }
            func lines(_ text: [Substring], _ y: Double) {
                for (row, line) in text.enumerated() {
                    context.draw(Text(line).font(.system(size: 11, design: .monospaced)).foregroundColor(.white),
                                 at: CGPoint(x: 1, y: y + Double(row) * 12), anchor: .topLeading)
                }
            }
            if case .flight = cinema.page {
                picture("c.bmp", -time / 457, 0)
                picture("d.bmp", -time / 157, 0)
                picture("e.bmp", 0, 0)
                let x = time / 142, y = 86 - time / 333
                picture("f.bmp", x, y)
                if cinema.time / 500 % 2 == 0 {
                    // Crosshairs that follow the ship.
                    var path = Path(CGRect(x: x - 0.5, y: y - 0.5, width: 9, height: 9))
                    for (a, b) in [((x + 4, 0), (x + 4, y)), ((x + 4, y + 9), (x + 4, 128)),
                                   ((0, y + 4), (x, y + 4)), ((x + 9, y + 4), (128, y + 4))] {
                        path.move(to: CGPoint(x: a.0, y: a.1))
                        path.addLine(to: CGPoint(x: b.0, y: b.1))
                    }
                    context.stroke(path, with: .color(Color(red: 0.73, green: 0, blue: 0)))
                }
                return
            }
            let scroll = Double(Int(time / 157) % 192)
            picture("c.bmp", scroll, 0)
            picture("c.bmp", scroll - 192, 0)
            switch cinema.page {
            case .text(let text):
                lines(wrap(String(text.prefix(cinema.time / 25)), of: text), 0)
            case .credits:
                let text = Game.credits.split(separator: "\n", omittingEmptySubsequences: false)
                lines(text, 64 + 64 - Double(min(cinema.time, Cinema.creditsTime)) / 62)
            default: break
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        switch cinema.page {
        case .text(let text): return text.replacingOccurrences(of: "|", with: " ")
        case .credits: return Game.credits
        default: return "A ship approaches Mars"
        }
    }

    /// Breaks the visible part of a text where the lines of the whole text end.
    private func wrap(_ visible: String, of text: String) -> [Substring] {
        var rest = Substring(visible)
        var lines: [Substring] = []
        for paragraph in text.split(separator: "|", omittingEmptySubsequences: false) {
            var line = 0
            var lengths: [Int] = []
            for word in paragraph.split(separator: " ") {
                if line > 0 && line + 1 + word.count > 18 {
                    lengths.append(line)
                    line = word.count
                } else {
                    line += word.count + (line > 0 ? 1 : 0)
                }
            }
            for length in lengths + [line] {
                lines.append(rest.prefix(length))
                rest = rest.dropFirst(length + 1)
            }
        }
        return lines
    }
}
