import AppKit
import Observation

struct SpotifyTrack: Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var artwork: URL?
    /// In seconds.
    var duration: Double
}

/// What Spotify is playing, and the buttons to control it.
@MainActor
@Observable
final class SpotifyController {
    enum Status: Sendable { case notInstalled, notRunning, needsPermission, denied, ready }

    private(set) var status = Status.notRunning
    private(set) var track: SpotifyTrack?
    private(set) var isPlaying = false
    private(set) var position = 0.0
    /// From 0 to 1.
    private(set) var volume = 0.0
    private(set) var artwork: CGImage?

    @ObservationIgnored private let remote = SpotifyRemote()
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var artworkURL: URL?
    /// Counts the changes made here, so a reading that was already on its way can't undo them.
    @ObservationIgnored private var changes = 0

    /// Spotify is only asked for its state while the panel is open.
    func setActive(_ active: Bool) {
        polling?.cancel()
        polling = nil
        guard active else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Controls

    func playPause() {
        isPlaying.toggle()
        send(.playPause)
    }

    func next() { send(.next) }
    func previous() { send(.previous) }

    func seek(to fraction: Double) {
        guard let track else { return }
        position = fraction * track.duration
        send(.seek(position))
    }

    func setVolume(_ fraction: Double) {
        volume = fraction
        send(.setVolume(Int((fraction * 100).rounded())))
    }

    func openSpotify() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyRemote.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// Shows the macOS question "Gizmo wants to control Spotify".
    func askForPermission() {
        Task {
            _ = await remote.permission(askIfNeeded: true)
            await refresh()
        }
    }

    func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }

    private func send(_ command: SpotifyRemote.Command) {
        changes += 1
        Task {
            await remote.send(command)
            // Spotify needs a moment before it reports the new state.
            try? await Task.sleep(for: .milliseconds(200))
            await refresh()
        }
    }

    // MARK: State

    private func refresh() async {
        let changesBefore = changes
        let (status, snapshot) = await remote.state(knownTrack: track)
        guard status == .ready else { return clear(status) }
        guard changes == changesBefore else { return }
        guard let snapshot else { return } // Spotify was busy; the next refresh tries again

        set(\.status, to: .ready)
        set(\.track, to: snapshot.track)
        set(\.isPlaying, to: snapshot.isPlaying)
        set(\.position, to: snapshot.position)
        set(\.volume, to: snapshot.volume)
        loadArtwork(snapshot.track?.artwork)
    }

    /// Leaves values that didn't change alone, so nothing is redrawn for them.
    private func set<Value: Equatable>(_ property: ReferenceWritableKeyPath<SpotifyController, Value>, to value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }

    private func clear(_ status: Status) {
        set(\.status, to: status)
        set(\.track, to: nil)
        set(\.isPlaying, to: false)
        loadArtwork(nil)
    }

    private func loadArtwork(_ url: URL?) {
        guard url != artworkURL else { return }
        artworkURL = url
        artwork = nil
        guard let url, url.scheme == "https" else { return }
        Task {
            // Covers come at 640 pixels but are shown at 96, so shrink them once, in the background.
            let cover = await Task.detached { () -> CGImage? in
                guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
                return ImageReader.thumbnail(data, pixels: 96)
            }.value
            if artworkURL == url { artwork = cover }
        }
    }

    #if DEBUG
    func showSample(playing: Bool = true) {
        status = .ready
        track = SpotifyTrack(id: "sample", title: "A Song With Quite a Long Title for One Line (Remastered)",
                             artist: "Sample Artist", artwork: nil, duration: 215)
        isPlaying = playing
        position = 83
        volume = 0.6
    }
    #endif
}

/// Sends Apple events to Spotify: the same thing AppleScript does, minus the script.
/// Everything runs on one background queue because Spotify can take a while to answer.
private final class SpotifyRemote: Sendable {
    static let bundleID = "com.spotify.client"

    enum Command: Sendable { case playPause, next, previous, seek(Double), setVolume(Int) }
    enum Permission: Sendable { case allowed, notAskedYet, denied, notRunning }
    struct Snapshot: Sendable {
        var track: SpotifyTrack?
        var isPlaying: Bool
        var position: Double
        var volume: Double
    }

    private static let timeout: TimeInterval = 2
    private let queue = DispatchQueue(label: "spotify")

    func permission(askIfNeeded: Bool) async -> Permission {
        await onQueue { Self.permission(askIfNeeded: askIfNeeded) }
    }

    private static func permission(askIfNeeded: Bool) -> Permission {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        let result = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, askIfNeeded)
        return switch Int(result) {
        case Int(noErr): .allowed
        case errAEEventWouldRequireUserConsent: .notAskedYet
        case procNotFound: .notRunning
        default: .denied
        }
    }

    /// Whether Spotify can be controlled and, if so, what it is doing. The second part is nil if it didn't answer.
    func state(knownTrack: SpotifyTrack?) async -> (SpotifyController.Status, Snapshot?) {
        await onQueue {
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty else {
                let isInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) != nil
                return (isInstalled ? .notRunning : .notInstalled, nil)
            }
            return switch Self.permission(askIfNeeded: false) {
            case .allowed: (.ready, Self.snapshot(knownTrack: knownTrack))
            case .notAskedYet: (.needsPermission, nil)
            case .denied: (.denied, nil)
            case .notRunning: (.notRunning, nil)
            }
        }
    }

    func send(_ command: Command) async {
        await onQueue {
            switch command {
            case .playPause: _ = Self.event("spfy", "PlPs")
            case .next: _ = Self.event("spfy", "Next")
            case .previous: _ = Self.event("spfy", "Prev")
            case .seek(let seconds): Self.set("pPos", to: NSAppleEventDescriptor(double: seconds))
            case .setVolume(let percent): Self.set("pVol", to: NSAppleEventDescriptor(int32: Int32(percent)))
            }
        }
    }

    private static func snapshot(knownTrack: SpotifyTrack?) -> Snapshot? {
        guard let state = get("pPlS")?.enumCodeValue else { return nil }
        let current = property("pTrk")
        var track: SpotifyTrack?
        if let id = get("ID  ", of: current)?.stringValue, !id.isEmpty {
            // Details never change for a given track, so only ask for them once.
            track = knownTrack?.id == id ? knownTrack : SpotifyTrack(
                id: id,
                title: get("pnam", of: current)?.stringValue ?? "",
                artist: get("pArt", of: current)?.stringValue ?? "",
                artwork: get("aUrl", of: current)?.stringValue.flatMap(URL.init(string:)),
                duration: (get("pDur", of: current)?.doubleValue ?? 0) / 1000)
        }
        return Snapshot(track: track,
                        isPlaying: state == code("kPSP"),
                        position: get("pPos")?.doubleValue ?? 0,
                        volume: (get("pVol")?.doubleValue ?? 0) / 100)
    }

    private func onQueue<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: Apple events

    private static func code(_ string: StaticString) -> FourCharCode {
        string.withUTF8Buffer { $0.reduce(0) { $0 << 8 | FourCharCode($1) } }
    }

    private static func get(_ name: StaticString, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor? {
        event("core", "getd", [("----", property(name, of: container))])
    }

    private static func set(_ name: StaticString, to value: NSAppleEventDescriptor) {
        _ = event("core", "setd", [("----", property(name)), ("data", value)])
    }

    /// "property <name> of <container>", where an empty container means Spotify itself.
    private static func property(_ name: StaticString, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private static func event(_ eventClass: StaticString, _ eventID: StaticString,
                              _ parameters: [(StaticString, NSAppleEventDescriptor)] = []) -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: code(eventClass), eventID: code(eventID),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        for (keyword, value) in parameters { event.setParam(value, forKeyword: code(keyword)) }
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: timeout),
              reply.paramDescriptor(forKeyword: code("errn")) == nil else { return nil }
        return reply.paramDescriptor(forKeyword: code("----"))
    }
}
