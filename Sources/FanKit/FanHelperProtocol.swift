import Foundation

public enum FanHelperInfo {
    /// Name of the background service, its program and its launchd file.
    public static let serviceName = "local.macthingz.fanhelper"
    public static let installedPath = "/Library/PrivilegedHelperTools/local.macthingz.fanhelper"
}

/// Everything the app can ask the root helper to do. Kept this small on purpose:
/// the worst a misbehaving caller can do is pick a speed within the fan's own limits.
@objc public protocol FanHelperProtocol {
    /// Holds each fan at a speed, in fan order. Replies with a problem, or nil if it worked.
    func setManual(_ rpm: [Double], reply: @escaping @Sendable (String?) -> Void)

    /// Gives the fans back to macOS.
    func setAutomatic(reply: @escaping @Sendable (String?) -> Void)

    /// Whether manual control is still on, and a note if the heat or a safety rule changed something.
    /// Also tells the helper that the app is alive; without it, the fans go back to macOS.
    func status(reply: @escaping @Sendable (Bool, String?) -> Void)
}
