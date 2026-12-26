import SwiftUI

/// What the notch is showing right now, and how big it is.
@MainActor
@Observable
final class NotchState {
    var isOpen = false
    var notchSize = CGSize(width: 185, height: 32)
    /// True on a Mac without a notch, where the app draws one itself. There is no camera in the way
    /// then, so the numbers sit inside it and it covers less of the menu bar.
    var isDrawn = false

    /// Live numbers beside the closed notch.
    var showsNumbers = UserDefaults.standard.object(forKey: "showsNumbers") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsNumbers, forKey: "showsNumbers") }
    }

    enum FansPage { case sliders, presets }
    private(set) var fansPage = FansPage.sliders

    /// True while naming a preset. The panel then takes the keyboard and stays open.
    private(set) var isTyping = false
    @ObservationIgnored var onTypingChange: () -> Void = {}

    func show(_ page: FansPage) {
        guard page != fansPage else { return }
        setTyping(false)
        fansPage = page
    }

    func setTyping(_ typing: Bool) {
        guard typing != isTyping else { return }
        isTyping = typing
        onTypingChange()
    }

    static let wingWidth: CGFloat = 86
    /// About as wide as a real one, and just enough for the numbers.
    static let drawnWidth: CGFloat = 188
    static let openSize = CGSize(width: 580, height: 338)

    var closedSize: CGSize {
        if isDrawn { return notchSize }
        return CGSize(width: notchSize.width + (showsNumbers ? Self.wingWidth * 2 : 0), height: notchSize.height)
    }
}

enum Palette {
    static let primary = Color(red: 0.937, green: 0.937, blue: 0.937)
    static let secondary = Color(red: 0.612, green: 0.612, blue: 0.612)
    static let tile = Color.white.opacity(0.07)
    static let blue = Color(red: 0.200, green: 0.549, blue: 0.929)
    static let orange = Color(red: 0.906, green: 0.400, blue: 0.141)
}

// MARK: - Closed

struct ClosedNumbers: View {
    let state: NotchState
    let stats: StatsStore

    var body: some View {
        HStack(spacing: 0) {
            number(icon: "cpu", text: stats.cpuText, label: "CPU load")
                .padding(.leading, 6)
            Spacer(minLength: state.isDrawn ? 0 : state.notchSize.width)
            number(icon: "arrow.down", text: stats.downloadText, label: "Download speed")
                .padding(.trailing, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func number(icon: String, text: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Palette.secondary)
            Text(text)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Palette.primary)
        }
        .lineLimit(1)
        .fixedSize()
        .frame(width: NotchState.wingWidth - 6) // the flared corners use 6 points at the outer edge
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }
}

// MARK: - Open

struct OpenPanel: View {
    let state: NotchState
    let stats: StatsStore
    let fanControl: FanControl
    let presets: FanPresets
    let spotify: SpotifyController
    let clipboard: ClipboardHistory
    let quit: () -> Void

    // Each tile is its own view and reads its own numbers, so a new number only redraws that tile.
    var body: some View {
        VStack(spacing: 8) {
            PanelHeader(state: state, quit: quit)
            HStack(spacing: 8) {
                CPUTile(stats: stats)
                MemoryTile(stats: stats)
                NetworkTile(stats: stats)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                ClipboardTile(clipboard: clipboard, state: state)
                    .frame(width: 200)
                FansTile(stats: stats, control: fanControl, presets: presets, state: state)
            }
            .frame(height: 92)
            SpotifyTile(spotify: spotify)
                .frame(height: 68)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PanelHeader: View {
    let state: NotchState
    let quit: () -> Void

    /// Made small once, instead of shrinking the full-size icon every time.
    private static let logo = NSImage(named: "AppIcon")?.thumbnail(points: 22)

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                if let logo = Self.logo {
                    Image(decorative: logo, scale: 1).resizable().frame(width: 22, height: 22)
                }
                Text("Gizmo")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
            }
            Spacer()
            iconButton(state.showsNumbers ? "eye" : "eye.slash",
                       help: state.showsNumbers ? "Hide the numbers beside the notch" : "Show the numbers beside the notch") {
                state.showsNumbers.toggle()
            }
            iconButton("power", help: "Quit Gizmo", action: quit)
        }
        // A drawn notch can be lower than a real one; the logo needs the room.
        .frame(height: max(state.notchSize.height, 32))
    }

    private func iconButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

extension NSImage {
    /// A copy at the given size, sharp on a Retina screen.
    func thumbnail(points: CGFloat) -> CGImage? {
        let pixels = Int(points * 2)
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

private struct CPUTile: View {
    let stats: StatsStore

    var body: some View {
        Tile(label: "CPU") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.percent(stats.history.cpu.last ?? 0)).tileValue()
                if let temperature = stats.cpuTemperature {
                    Text("\(Int(temperature.rounded()))°C")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                        .help("Hottest CPU core")
                }
            }
        } footer: {
            Sparkline(series: [.init(values: stats.history.cpu, color: Palette.blue)], ceiling: 1)
        }
    }
}

private struct MemoryTile: View {
    let stats: StatsStore

    var body: some View {
        Tile(label: "Memory") {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Format.gigabytes(stats.memory.used)).tileValue()
                Text("of \(Int(stats.memory.total / 1_073_741_824)) GB")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Spacer(minLength: 0)
                Text("\(Format.percent(stats.memory.fraction)) used")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                Meter(fraction: stats.memory.fraction, height: 6)
            }
        }
    }
}

private struct NetworkTile: View {
    let stats: StatsStore

    var body: some View {
        let history = stats.history
        Tile(label: "Network") {
            HStack(spacing: 10) {
                speed("arrow.down", history.download.last ?? 0, color: Palette.blue, label: "Download")
                speed("arrow.up", history.upload.last ?? 0, color: Palette.orange, label: "Upload")
            }
            .frame(height: 26)
        } footer: {
            // The graph scales to the busiest second shown, but never below 100 KB/s,
            // so background chatter doesn't look like a big download.
            let peak = max(history.download.max() ?? 0, history.upload.max() ?? 0, 100_000)
            Sparkline(series: [
                .init(values: history.upload, color: Palette.orange),
                .init(values: history.download, color: Palette.blue),
            ], ceiling: peak)
        }
    }

    private func speed(_ icon: String, _ value: Double, color: Color, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
            Text(Format.speed(value))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.primary)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(Format.speed(value))
    }
}

private struct Tile<Value: View, Footer: View>: View {
    let label: String
    @ViewBuilder let value: Value
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.secondary)
            value
            footer.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct Meter: View {
    let fraction: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Palette.blue.opacity(0.25))
            Capsule().fill(Palette.blue)
                .frame(width: fraction > 0 ? max(geometry.size.width * min(fraction, 1), height) : 0)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The last minute as a line, newest on the right.
private struct Sparkline: View {
    struct Series {
        let values: [Double]
        let color: Color
    }

    let series: [Series]
    let ceiling: Double

    var body: some View {
        Canvas { context, size in
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - 0.5))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            context.stroke(baseline, with: .color(.white.opacity(0.15)), lineWidth: 1)

            for line in series where line.values.count > 1 {
                let step = size.width / CGFloat(StatsStore.historyLength - 1)
                let start = size.width - step * CGFloat(line.values.count - 1)
                let points = line.values.enumerated().map { index, value in
                    CGPoint(x: start + step * CGFloat(index),
                            y: 1 + (size.height - 2) * (1 - min(max(value / ceiling, 0), 1)))
                }
                var path = Path()
                path.addLines(points)
                context.stroke(path, with: .color(line.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

private extension Text {
    func tileValue() -> some View {
        font(.system(size: 22, weight: .semibold).monospacedDigit())
            .foregroundStyle(Palette.primary)
            .frame(height: 26)
    }
}
