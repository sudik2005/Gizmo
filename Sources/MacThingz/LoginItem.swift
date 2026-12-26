import Foundation
import ServiceManagement

/// Opens the app when you log in. macOS lists it in System Settings > General > Login Items,
/// which is also where to turn it off.
@MainActor
enum LoginItem {
    private static let registeredKey = "registeredLoginItem"
    private static let pathKey = "loginItemPath"

    /// Registers on the first launch, and again if the app was moved, because macOS remembers where
    /// it was. Turning it off in System Settings stays off.
    static func registerIfNeeded() {
        // Only the packaged app can be a login item, not a build run from the terminal.
        guard Bundle.main.bundleIdentifier != nil, !Edition.isShared else { return }
        let defaults = UserDefaults.standard
        let path = Bundle.main.bundlePath
        guard defaults.string(forKey: pathKey) != path else { return }

        let wasRegistered = defaults.bool(forKey: registeredKey)
        if wasRegistered && SMAppService.mainApp.status == .requiresApproval { return }
        do {
            if wasRegistered { try? SMAppService.mainApp.unregister() }
            try SMAppService.mainApp.register()
            defaults.set(true, forKey: registeredKey)
            defaults.set(path, forKey: pathKey)
        } catch {
            NSLog("Couldn't register as a login item: %@", error.localizedDescription)
        }
    }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: "on"
        case .requiresApproval: "turned off in System Settings"
        case .notRegistered: "not registered"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }
}
