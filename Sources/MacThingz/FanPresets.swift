import Foundation
import Observation

struct FanPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// Speed of each fan in RPM, in fan order.
    var speeds: [Double]
}

/// Fan speeds saved by name. Kept in the app's preferences, so they survive a restart.
@MainActor
@Observable
final class FanPresets {
    static let nameLimit = 20
    private static let key = "fanPresets"

    private(set) var all: [FanPreset]

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([FanPreset].self, from: $0) } ?? []
    }

    /// Saving under a name that is already used updates that preset.
    func save(name: String, speeds: [Double]) {
        var name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
        if name.isEmpty { name = "Preset \(all.count + 1)" }
        let speeds = speeds.map { $0.rounded() }
        if let index = all.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            all[index].name = name
            all[index].speeds = speeds
        } else {
            all.append(FanPreset(name: name, speeds: speeds))
        }
        store()
    }

    func remove(_ preset: FanPreset) {
        all.removeAll { $0.id == preset.id }
        store()
    }

    private func store() {
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.key)
    }
}
