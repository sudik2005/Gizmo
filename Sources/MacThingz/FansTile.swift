import FanKit
import SwiftUI

/// Two pages: the sliders, and the saved presets to their right. Swiping left shows the presets.
struct FansTile: View {
    let stats: StatsStore
    let control: FanControl
    let presets: FanPresets
    let state: NotchState

    var body: some View {
        if control.setup == .unavailable {
            // Only the speeds: nothing to set, so no presets either.
            FanSlidersPage(stats: stats, control: control, state: state)
                .controlTile()
        } else {
            Pager(showsSecond: state.fansPage == .presets, cornerRadius: 12) {
                FanSlidersPage(stats: stats, control: control, state: state)
            } second: {
                FanPresetsPage(control: control, presets: presets, state: state)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .controlTile()
            .onSwipe { state.show($0 == .left ? .presets : .sliders) }
        }
    }
}

/// Shows which page is visible. Also a way to switch pages with a mouse.
private struct FansPageDots: View {
    let state: NotchState

    var body: some View {
        HStack(spacing: 0) {
            dot(.sliders, label: "Fan sliders")
            dot(.presets, label: "Fan presets")
        }
    }

    private func dot(_ page: NotchState.FansPage, label: String) -> some View {
        Button { state.show(page) } label: {
            Circle()
                .fill(state.fansPage == page ? Palette.primary : Color.white.opacity(0.28))
                .frame(width: 5, height: 5)
                .frame(width: 13, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(state.fansPage == page ? .isSelected : [])
    }
}

private struct FanSlidersPage: View {
    let stats: StatsStore
    let control: FanControl
    let state: NotchState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(stats.fans.count == 1 ? "Fan" : "Fans")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                if control.setup != .unavailable { FansPageDots(state: state) }
                if let note = control.note {
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(note)
                }
                Spacer(minLength: 0)
                modeControl
            }
            .frame(height: 20)
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                ForEach(stats.fans) { fan in fanColumn(fan) }
                if stats.fans.isEmpty && stats.hasDetails {
                    Text("No fans found")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.primary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var modeControl: some View {
        switch control.setup {
        case .unavailable:
            EmptyView()
        case .needed:
            PillButton("Turn on control…", help: "Installs a small helper. macOS asks for your password once.") {
                Task { await control.install() }
            }
        case .outdated:
            PillButton("Update control…", help: "The fan helper is from an older version. macOS asks for your password.") {
                Task { await control.install() }
            }
        case .inProgress:
            Text("Waiting for your password…")
                .font(.system(size: 10))
                .foregroundStyle(Palette.secondary)
        case .done:
            HStack(spacing: 2) {
                modeButton("Auto", isSelected: !control.isManual, help: "macOS decides the fan speed") {
                    await control.turnOnAutomatic()
                }
                modeButton("Manual", isSelected: control.isManual, help: "Set each fan's speed yourself") {
                    await control.turnOnManual(fans: stats.fans)
                }
            }
            .padding(2)
            .background(.white.opacity(0.08), in: Capsule())
        }
    }

    private func modeButton(_ title: String, isSelected: Bool, help: String,
                            action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            if !isSelected { Task { await action() } }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isSelected ? Palette.primary : Palette.secondary)
                .padding(.horizontal, 9)
                .frame(height: 16)
                .background(isSelected ? Color.white.opacity(0.18) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func fanColumn(_ fan: Fan) -> some View {
        let target = control.isManual && control.targets.indices.contains(fan.id) ? control.targets[fan.id] : nil
        return FanColumn(fan: fan, isOnlyFan: stats.fans.count == 1, target: target) { rpm in
            Task { await control.setTarget(rpm, fan: fan.id) }
        }
    }
}

private struct FanColumn: View {
    let fan: Fan
    /// Then there is nothing to tell apart, so it isn't named.
    let isOnlyFan: Bool
    /// Speed chosen by hand, or nil in Auto.
    let target: Double?
    let setTarget: (Double) -> Void

    @State private var dragged: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(isOnlyFan ? "Speed" : fan.name)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                // In Manual the chosen speed sits beside it, so there is no room for the unit.
                Text(target == nil ? Format.rpm(fan.rpm) : Format.rpmNumber(fan.rpm))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.primary)
                Spacer(minLength: 0)
                if let target {
                    Text("→ \(Int((dragged ?? target).rounded()).formatted())")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                        .accessibilityHidden(true)
                }
            }
            .lineLimit(1)
            Group {
                if let target {
                    DragSlider(value: fraction(target), color: Palette.blue, label: isOnlyFan ? "Fan speed" : "\(fan.name) fan speed",
                               valueText: { Format.rpm(rpm($0)) },
                               onDrag: { dragged = $0.map(rpm) },
                               onChange: { setTarget(rpm($0)) })
                } else {
                    Meter(fraction: fan.fraction, height: 4)
                }
            }
            .frame(height: 16)
        }
        .frame(maxWidth: .infinity)
    }

    /// The slider covers the fan's own range, in steps of 50 RPM.
    private func rpm(_ fraction: Double) -> Double {
        let value = fan.minimum + fraction * (fan.maximum - fan.minimum)
        return min(max((value / 50).rounded() * 50, fan.minimum), fan.maximum)
    }

    private func fraction(_ rpm: Double) -> Double {
        fan.maximum > fan.minimum ? (rpm - fan.minimum) / (fan.maximum - fan.minimum) : 0
    }
}

// MARK: - Presets

private struct FanPresetsPage: View {
    let control: FanControl
    let presets: FanPresets
    let state: NotchState

    @State private var name = ""
    @FocusState private var nameIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Presets")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                FansPageDots(state: state)
                Spacer(minLength: 0)
                if !state.isTyping {
                    PillButton("Save current…", help: "Save the speeds on the sliders as a preset") { state.setTyping(true) }
                        .disabled(!control.isManual)
                        .opacity(control.isManual ? 1 : 0.4)
                }
            }
            .frame(height: 20)
            .padding(.horizontal, 10)
            if state.isTyping {
                nameField.padding(.horizontal, 10)
            } else if let note = control.note {
                hint(note)
            }
            if presets.all.isEmpty {
                if !state.isTyping && control.note == nil {
                    hint(control.isManual ? "Save the speeds you've set, and they show up here."
                                          : "Swipe back, switch to Manual and set the sliders. Then save them here.")
                }
            } else {
                list
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var nameField: some View {
        HStack(spacing: 6) {
            TextField("Name, like Quiet", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Palette.primary)
                .focused($nameIsFocused)
                .onSubmit(save)
                .onExitCommand { state.setTyping(false) }
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            PillButton("Save", help: "Save this preset", action: save)
            PillButton("Cancel", help: "Don't save") { state.setTyping(false) }
        }
        .onAppear {
            name = ""
            nameIsFocused = true
        }
    }

    private func save() {
        guard state.isTyping else { return }
        presets.save(name: name, speeds: control.targets)
        state.setTyping(false)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(presets.all) { preset in
                    FanPresetRow(preset: preset, isActive: control.isManual && control.targets.map { $0.rounded() } == preset.speeds,
                                 apply: { Task { await control.apply(preset.speeds) } },
                                 remove: { presets.remove(preset) })
                }
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 5)
        }
        .scrollIndicators(.never)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Palette.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
    }
}

private struct FanPresetRow: View {
    let preset: FanPreset
    let isActive: Bool
    let apply: () -> Void
    let remove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Button(action: apply) {
                HStack(spacing: 5) {
                    Image(systemName: isActive ? "checkmark" : "fan")
                        .font(.system(size: 9, weight: isActive ? .bold : .regular))
                        .foregroundStyle(isActive ? Palette.primary : Palette.secondary)
                        .frame(width: 14)
                    Text(preset.name)
                        .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(Palette.primary)
                    Spacer(minLength: 4)
                    Text(preset.speeds.map { Format.rpmNumber($0) }.joined(separator: " / "))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Palette.secondary)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Set the left and right fan to these speeds")
            .accessibilityAddTraits(isActive ? .isSelected : [])
            if isHovered {
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete this preset")
                .accessibilityLabel("Delete \(preset.name)")
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 20)
        .background(.white.opacity(isHovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .onHover { isHovered = $0 }
    }
}
