import AppKit
import FanKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let stats = StatsStore()
    private let fanControl = FanControl()
    private let presets = FanPresets()
    private let spotify = SpotifyController()
    private let clipboard = ClipboardHistory()
    private var notch: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        stats.start()
        notch = NotchController(stats: stats, fanControl: fanControl, presets: presets,
                                spotify: spotify, clipboard: clipboard)
        notch?.show()
        #if DEBUG
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--demo"), index + 1 < arguments.count {
            // Returns before the clipboard is read, so it never ends up in the pictures.
            Task { await notch?.runDemo(savingTo: arguments[index + 1]) }
            return
        }
        if arguments.contains("--bench") {
            Task { await notch?.runBenchmark() }
            return
        }
        #endif
        LoginItem.registerIfNeeded()
        clipboard.start()
    }
}

/// `MacThingz --print` writes a few readings to the terminal, to compare with other tools.
@MainActor
func printReadings() async {
    print("Open at login: \(LoginItem.statusText)")
    let stats = StatsStore()
    stats.isPanelOpen = true
    await stats.sample()
    for _ in 1...5 {
        try? await Task.sleep(for: .seconds(1))
        await stats.sample()
        let history = stats.history
        let fans = stats.fans.map { "\($0.name) \(Format.rpm($0.rpm))" }.joined(separator: ", ")
        print("CPU \(Format.percent(history.cpu.last ?? 0)) | memory \(Format.gigabytes(stats.memory.used)) GB",
              "| down \(Format.speed(history.download.last ?? 0)), up \(Format.speed(history.upload.last ?? 0))",
              "| \(stats.cpuTemperature.map { "\(Int($0.rounded()))°C" } ?? "no temperature") | \(fans)")
    }
}

#if DEBUG
/// `MacThingz --try-fans <service> [seconds]` switches the fans to Manual, changes one, waits, then either goes
/// back to Auto or, with `--crash`, disappears without saying goodbye.
@MainActor
func tryFans(service: String, seconds: Int, crash: Bool) async {
    let control = FanControl(serviceName: service)
    let fans = SensorReader().fans()
    func report(_ step: String) { print(step, "manual:", control.isManual, "targets:", control.targets, "note:", control.note ?? "none") }

    await control.turnOnManual(fans: fans)
    report("turned on")
    await control.setTarget(3000, fan: 0)
    report("left to 3000")
    for second in 1...seconds {
        try? await Task.sleep(for: .seconds(1))
        if second % 4 == 0 || second == seconds { report("after \(second)s") }
    }
    if crash { kill(getpid(), SIGKILL) }
    await control.turnOnAutomatic()
    report("turned off")
}
#endif

let arguments = CommandLine.arguments
// For someone whose Mac shows no temperature: the output says which sensors it has.
if arguments.contains("--sensors") {
    print(TemperatureFinder.report())
    exit(0)
}
if arguments.contains("--print") {
    Task {
        await printReadings()
        exit(0)
    }
    dispatchMain()
}
#if DEBUG
if let index = arguments.firstIndex(of: "--try-fans"), index + 1 < arguments.count {
    Task {
        let seconds = index + 2 < arguments.count ? Int(arguments[index + 2]) : nil
        await tryFans(service: arguments[index + 1], seconds: seconds ?? 5, crash: arguments.contains("--crash"))
        exit(0)
    }
    dispatchMain()
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
