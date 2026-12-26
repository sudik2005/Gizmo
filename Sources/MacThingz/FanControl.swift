import AppKit
import FanKit
import Observation

/// The app's side of manual fan control. The root helper does the actual work and enforces the
/// safety rules; this asks for speeds and keeps telling the helper that the app is alive.
@MainActor
@Observable
final class FanControl {
    /// `unavailable` is for the copy for other people, which comes without the helper.
    enum Setup: Sendable { case unavailable, needed, inProgress, outdated, done }

    private(set) var setup = Edition.isShared ? Setup.unavailable : .needed
    private(set) var isManual = false
    /// Chosen speed for each fan, in fan order.
    private(set) var targets: [Double] = []
    /// Short message for the panel, such as why the fans went back to Auto.
    private(set) var note: String?

    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private let serviceName: String

    private static let heartbeatInterval = Duration.seconds(2)

    init(serviceName: String = FanHelperInfo.serviceName) {
        self.serviceName = serviceName
        refreshSetup()
    }

    // MARK: Controls

    func turnOnManual(fans: [Fan]) async {
        // Start from the current speeds, so switching to Manual doesn't cause a jump.
        targets = fans.map { max($0.rpm, $0.minimum) }
        note = nil
        await sendTargets()
    }

    /// Switches to Manual at these speeds, one per fan. The helper checks them against the fans.
    func apply(_ speeds: [Double]) async {
        guard setup == .done else {
            note = setup == .outdated ? "Update fan control first" : "Turn on fan control first"
            return
        }
        targets = speeds
        note = nil
        await sendTargets()
    }

    func setTarget(_ rpm: Double, fan index: Int) async {
        guard isManual, targets.indices.contains(index) else { return }
        targets[index] = rpm
        await sendTargets()
    }

    func turnOnAutomatic() async {
        let problem = await call { helper, reply in helper.setAutomatic(reply: reply) }
        // Closing the connection also hands the fans back, in case that message didn't arrive.
        endManual(note: problem)
    }

    private func sendTargets() async {
        let rpm = targets
        let problem = await call { helper, reply in helper.setManual(rpm, reply: reply) }
        if let problem {
            endManual(note: problem)
        } else {
            isManual = true
            note = Self.otherFanAppNote
            startHeartbeat()
        }
    }

    private func endManual(note: String?) {
        heartbeat?.cancel()
        heartbeat = nil
        isManual = false
        self.note = note
        connection?.invalidate()
        connection = nil
    }

    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        heartbeat = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.heartbeatInterval)
                guard !Task.isCancelled, let self else { return }
                let status = await self.status()
                guard !Task.isCancelled, self.isManual else { return }
                if status.isManual {
                    // Includes the helper's message while the fans run at full speed because of heat.
                    let note = status.note ?? Self.otherFanAppNote
                    if self.note != note { self.note = note }
                } else {
                    self.endManual(note: status.note ?? "Back to Auto: the fan helper restarted")
                }
            }
        }
    }

    // MARK: Talking to the helper

    private func helperConnection() -> NSXPCConnection {
        if let connection { return connection }
        // The real helper is a system service; the test one in debug builds is not.
        let new = NSXPCConnection(machServiceName: serviceName,
                                  options: serviceName == FanHelperInfo.serviceName ? .privileged : [])
        new.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
        new.resume()
        connection = new
        return new
    }

    /// Sends one request and returns the problem, if any. XPC calls exactly one of the two handlers.
    private func call(_ request: (FanHelperProtocol, @escaping @Sendable (String?) -> Void) -> Void) async -> String? {
        await withCheckedContinuation { continuation in
            let proxy = helperConnection().remoteObjectProxyWithErrorHandler { @Sendable _ in
                continuation.resume(returning: "Can't reach the fan helper")
            }
            guard let helper = proxy as? FanHelperProtocol else {
                return continuation.resume(returning: "Can't reach the fan helper")
            }
            request(helper) { @Sendable problem in continuation.resume(returning: problem) }
        }
    }

    private func status() async -> (isManual: Bool, note: String?) {
        await withCheckedContinuation { continuation in
            let proxy = helperConnection().remoteObjectProxyWithErrorHandler { @Sendable _ in
                continuation.resume(returning: (false, nil))
            }
            guard let helper = proxy as? FanHelperProtocol else {
                return continuation.resume(returning: (false, nil))
            }
            helper.status { @Sendable isManual, note in continuation.resume(returning: (isManual, note)) }
        }
    }

    /// Macs Fan Control changes the same settings, so the two would undo each other.
    private static var otherFanAppNote: String? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.crystalidea.macsfancontrol").isEmpty
            ? nil : "Quit Macs Fan Control too"
    }

    // MARK: Installing the helper

    nonisolated private static var bundledHelper: URL? { Bundle.main.url(forAuxiliaryExecutable: "FanHelper") }
    private static var installScript: URL? { Bundle.main.url(forResource: "fan-helper", withExtension: "sh") }

    /// Compares the installed helper with the one in the app. Reads both files, so not on the main thread.
    func refreshSetup() {
        Task {
            guard setup != .inProgress && setup != .unavailable else { return }
            let current = await Self.readSetup()
            // Installing may have started in the meantime.
            if setup != .inProgress && setup != current { setup = current }
        }
    }

    nonisolated private static func readSetup() async -> Setup {
        await Task.detached {
            let files = FileManager.default
            guard files.fileExists(atPath: FanHelperInfo.installedPath) else { return .needed }
            guard let bundled = bundledHelper else { return .done }
            return files.contentsEqual(atPath: bundled.path, andPath: FanHelperInfo.installedPath) ? .done : .outdated
        }.value
    }

    /// Installs or updates the helper. macOS shows its own password window; the app never sees the password.
    func install() async {
        guard setup != .inProgress && setup != .unavailable else { return }
        guard let helper = Self.bundledHelper, let script = Self.installScript else {
            note = "The fan helper is missing from the app"
            return
        }
        setup = .inProgress
        note = nil
        if isManual { await turnOnAutomatic() }
        let problem = await Task.detached { Self.runInstaller(helper: helper, script: script) }.value
        setup = await Self.readSetup()
        note = problem
    }

    nonisolated private static func runInstaller(helper: URL, script: URL) -> String? {
        let files = FileManager.default
        do {
            // Copied out first, because macOS can stop root from reading the Documents folder.
            let staging = files.temporaryDirectory.appendingPathComponent("macthingz-\(UUID().uuidString)")
            try files.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: staging) }
            let stagedHelper = staging.appendingPathComponent("helper")
            let stagedScript = staging.appendingPathComponent("install.sh")
            try files.copyItem(at: helper, to: stagedHelper)
            try files.copyItem(at: script, to: stagedScript)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [
                "-e", "on run argv",
                "-e", "do shell script \"/bin/bash \" & quoted form of item 1 of argv & \" install \" & quoted form of item 2 of argv & \" \" & quoted form of item 3 of argv with prompt \"Gizmo wants to install a small helper that controls your fans. You only need to do this once.\" with administrator privileges",
                "-e", "end run",
                stagedScript.path, stagedHelper.path, String(getuid()),
            ]
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()

            if process.terminationStatus == 0 { return nil }
            if message.contains("-128") { return nil } // the password window was cancelled
            return "Install failed: \(message.trimmingCharacters(in: .whitespacesAndNewlines))"
        } catch {
            return "Install failed: \(error.localizedDescription)"
        }
    }

    #if DEBUG
    func showSample(manual: Bool) {
        setup = .done
        isManual = manual
        targets = [3000, 4200]
    }
    #endif
}
