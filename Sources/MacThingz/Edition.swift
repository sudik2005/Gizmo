import Foundation

/// `scripts/build.sh --share` marks the copy it makes for other people. That copy only shows the fan speed,
/// because changing it was only tested on one Mac model, and it doesn't open at login unless they set that up.
enum Edition {
    static let isShared = Bundle.main.object(forInfoDictionaryKey: "GizmoSharedCopy") as? Bool ?? false
}
