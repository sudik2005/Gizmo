import SwiftUI

// MARK: - Clipboard

struct ClipboardTile: View {
    let clipboard: ClipboardHistory
    let state: NotchState

    @State private var scroll = ScrollPosition()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Clipboard")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                Spacer(minLength: 0)
                if clipboard.justCopied != nil {
                    Text("Copied")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.primary)
                } else if clipboard.isAllowed && !clipboard.items.isEmpty {
                    Button("Clear") { clipboard.clear() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                        .help("Forget everything in this list")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 14)
            content
        }
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .controlTile()
    }

    @ViewBuilder private var content: some View {
        if !clipboard.isAllowed {
            VStack(alignment: .leading, spacing: 6) {
                message("Remembers what you copy")
                PillButton("Turn on…", help: "In System Settings, set Gizmo to always allow") { clipboard.askForAccess() }
            }
            .padding(.horizontal, 10)
        } else if clipboard.items.isEmpty {
            message("Copy something and it shows up here")
                .padding(.horizontal, 10)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(clipboard.items) { item in
                        ClipboardRow(item: item, copy: { clipboard.copy(item) }, remove: { clipboard.remove(item) })
                    }
                }
                .padding(.horizontal, 5)
                .padding(.bottom, 5)
            }
            .scrollIndicators(.never)
            .scrollPosition($scroll)
            .onChange(of: state.isOpen) { _, isOpen in
                if isOpen { scroll.scrollTo(edge: .top) } // the newest item, wherever the list was left
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous))
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Palette.primary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    let copy: () -> Void
    let remove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Button(action: copy) {
                HStack(spacing: 5) {
                    icon.frame(width: 14, height: 14)
                    Text(item.title)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.title)
            .accessibilityHint("Copies it again")
            if isHovered {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove from the list")
                .accessibilityLabel("Remove from the list")
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 20)
        .background(.white.opacity(isHovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .onHover { isHovered = $0 }
    }

    @ViewBuilder private var icon: some View {
        if let thumbnail = item.thumbnail {
            Image(decorative: thumbnail, scale: 1)
                .resizable()
                .scaledToFill()
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        } else {
            Image(systemName: item.kind == .files ? "doc" : item.kind == .image ? "photo" : "text.alignleft")
                .font(.system(size: 9))
                .foregroundStyle(Palette.secondary)
        }
    }
}

// MARK: - Spotify

struct SpotifyTile: View {
    let spotify: SpotifyController

    var body: some View {
        HStack(spacing: 10) {
            switch spotify.status {
            case .ready:
                player
            case .notInstalled:
                message("Spotify isn't installed")
            case .notRunning:
                message("Spotify isn't open")
                PillButton("Open Spotify", help: "Starts the Spotify app") { spotify.openSpotify() }
            case .needsPermission:
                message("Control Spotify from here")
                PillButton("Connect…", help: "macOS asks if Gizmo may control Spotify") { spotify.askForPermission() }
            case .denied:
                message("macOS is blocking control of Spotify")
                PillButton("Open Settings", help: "Turn on Spotify under Gizmo") { spotify.openPermissionSettings() }
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .controlTile()
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var player: some View {
        cover
        if let track = spotify.track {
            VStack(alignment: .leading, spacing: 1) {
                Group {
                    Text(track.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.primary)
                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondary)
                    }
                }
                .lineLimit(1)
                .help(track.artist.isEmpty ? track.title : "\(track.title) by \(track.artist)")
                SpotifyProgress(spotify: spotify, track: track)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            message("Nothing playing")
        }
        HStack(spacing: 2) {
            playerButton("backward.fill", size: 12, label: "Previous") { spotify.previous() }
            playerButton(spotify.isPlaying ? "pause.fill" : "play.fill", size: 17,
                         label: spotify.isPlaying ? "Pause" : "Play") { spotify.playPause() }
            playerButton("forward.fill", size: 12, label: "Next") { spotify.next() }
        }
        HStack(spacing: 5) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 9))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            DragSlider(value: spotify.volume, color: Palette.primary, label: "Spotify volume",
                       valueText: Format.percent, onChange: { spotify.setVolume($0) })
                .frame(width: 64, height: 16)
        }
    }

    private var cover: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let artwork = spotify.artwork {
                Image(decorative: artwork, scale: 2).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").foregroundStyle(Palette.secondary)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }

    private func playerButton(_ icon: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .foregroundStyle(Palette.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Separate from the rest of the tile, because this is all that changes every second.
private struct SpotifyProgress: View {
    let spotify: SpotifyController
    let track: SpotifyTrack

    /// Position being dragged to, from 0 to 1.
    @State private var seekPreview: Double?

    var body: some View {
        HStack(spacing: 6) {
            Text(Self.time(seekPreview.map { $0 * track.duration } ?? spotify.position))
            WaveSeekBar(progress: track.duration > 0 ? spotify.position / track.duration : 0,
                        isPlaying: spotify.isPlaying,
                        valueText: { Self.time($0 * track.duration) },
                        onDrag: { seekPreview = $0 }, onChange: { spotify.seek(to: $0) })
                .frame(height: 16)
            Text(Self.time(track.duration))
        }
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(Palette.secondary)
    }

    private static func time(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

// MARK: - Shared pieces

struct PillButton: View {
    let title: String
    let help: String
    let action: () -> Void

    init(_ title: String, help: String, action: @escaping () -> Void) {
        self.title = title
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.primary)
                .padding(.horizontal, 10)
                .frame(height: 20)
                .background(.white.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(help)
    }
}

/// Something you drag sideways to pick a value from 0 to 1. Also works while another app is in front.
/// The change is sent when the mouse is released.
struct DragControl<Content: View>: View {
    let value: Double
    let label: String
    let valueText: (Double) -> String
    /// Space at each end that the value doesn't cover, such as half a knob.
    var inset: CGFloat = 0
    var onDrag: (Double?) -> Void = { _ in }
    let onChange: (Double) -> Void
    /// Draws the control for a value, which is the dragged one during a drag.
    @ViewBuilder let content: (Double) -> Content

    @State private var dragged: Double?

    var body: some View {
        GeometryReader { geometry in
            content(min(max(dragged ?? value, 0), 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragged = min(max((drag.location.x - inset) / max(geometry.size.width - inset * 2, 1), 0), 1)
                        onDrag(dragged)
                    }
                    .onEnded { _ in
                        if let dragged { onChange(dragged) }
                        dragged = nil
                        onDrag(nil)
                    })
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText(value))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.05 : -0.05
            onChange(min(max(value + step, 0), 1))
        }
    }
}

struct DragSlider: View {
    let value: Double
    let color: Color
    let label: String
    let valueText: (Double) -> String
    var onDrag: (Double?) -> Void = { _ in }
    let onChange: (Double) -> Void

    private static let knob: CGFloat = 12

    var body: some View {
        DragControl(value: value, label: label, valueText: valueText, inset: Self.knob / 2,
                    onDrag: onDrag, onChange: onChange) { value in
            GeometryReader { geometry in
                let x = (geometry.size.width - Self.knob) * value
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.25)).frame(height: 4)
                    Capsule().fill(color).frame(width: x + Self.knob / 2, height: 4)
                    Circle().fill(Palette.primary).frame(width: Self.knob, height: Self.knob).offset(x: x)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

extension View {
    func controlTile() -> some View {
        background(Palette.tile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
