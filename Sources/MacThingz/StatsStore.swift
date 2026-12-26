import FanKit
import Foundation
import Observation

/// Reads the numbers away from the main thread, so a slow reading never holds up the panel.
private actor StatsSampler {
    struct Load: Sendable {
        var cpu: Double?
        var download: Double?
        var upload: Double?
    }

    struct Details: Sendable {
        var memory: MemoryUsage?
        var cpuTemperature: Double?
        var fans: [Fan]
    }

    private var cpuReader = CPUReader()
    private var networkReader = NetworkReader()
    private let memoryReader = MemoryReader()
    private let sensorReader = SensorReader()
    /// For Macs where the reader above finds nothing.
    private var temperatureFinder = TemperatureFinder()

    /// CPU and network since the last call.
    func load() -> Load {
        let speed = networkReader.read()
        return Load(cpu: cpuReader.read(), download: speed?.download, upload: speed?.upload)
    }

    func details() -> Details {
        Details(memory: memoryReader.read(), cpuTemperature: cpuTemperature(), fans: sensorReader.fans())
    }

    private func cpuTemperature() -> Double? {
        #if DEBUG
        if CommandLine.arguments.contains("--unknown-sensors") { return temperatureFinder.cpuTemperature() }
        #endif
        return sensorReader.cpuTemperature() ?? temperatureFinder.cpuTemperature()
    }
}

/// Holds the latest readings and one minute of history for the graphs.
@MainActor
@Observable
final class StatsStore {
    static let historyLength = 60

    struct History {
        var cpu: [Double] = []
        var download: [Double] = []
        var upload: [Double] = []
    }

    // Beside the closed notch. Kept as text, so nothing is redrawn while it reads the same.
    private(set) var cpuText = Format.percent(0)
    private(set) var downloadText = Format.speed(0)

    // In the open panel. These stand still while it is closed.
    private(set) var history = History()
    private(set) var memory = MemoryUsage()
    /// Hottest CPU core, in °C.
    private(set) var cpuTemperature: Double?
    private(set) var fans: [Fan] = []
    /// False until memory, temperature and fans have been read for the first time.
    private(set) var hasDetails = false

    @ObservationIgnored private let sampler = StatsSampler()
    @ObservationIgnored private var latest = History()
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// Memory, temperature and fans are only visible in the open panel, so they are only read then.
    @ObservationIgnored var isPanelOpen = false {
        didSet {
            guard isPanelOpen != oldValue else { return }
            publish()
            if isPanelOpen { Task { await readDetails() } }
        }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(100))
            }
        }
    }

    func sample() async {
        let load = await sampler.load()
        if let cpu = load.cpu { Self.append(cpu, to: &latest.cpu) }
        if let download = load.download { Self.append(download, to: &latest.download) }
        if let upload = load.upload { Self.append(upload, to: &latest.upload) }
        publish()
        if isPanelOpen { await readDetails() }
    }

    private func readDetails() async {
        let details = await sampler.details()
        guard isPanelOpen else { return }
        if let memory = details.memory { self.memory = memory }
        cpuTemperature = details.cpuTemperature
        fans = details.fans
        #if DEBUG
        if CommandLine.arguments.contains("--one-fan") {
            fans = [Fan(id: 0, name: "Fan 1", rpm: 2150, minimum: 1200, maximum: 7200)]
        }
        #endif
        if !hasDetails { hasDetails = true }
    }

    /// Updates only what can be seen now.
    private func publish() {
        if isPanelOpen {
            history = latest
        } else {
            let cpu = Format.percent(latest.cpu.last ?? 0)
            let download = Format.speed(latest.download.last ?? 0)
            if cpu != cpuText { cpuText = cpu }
            if download != downloadText { downloadText = download }
        }
    }

    private static func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }
}

enum Format {
    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// Network speed in the decimal units macOS uses: 340 KB/s, 1.2 MB/s, 48 MB/s.
    static func speed(_ bytesPerSecond: Double) -> String {
        let kilobytes = bytesPerSecond / 1000
        if kilobytes < 999.5 { return "\(Int(kilobytes.rounded())) KB/s" }
        let megabytes = kilobytes / 1000
        return megabytes < 9.95 ? String(format: "%.1f MB/s", megabytes) : "\(Int(megabytes.rounded())) MB/s"
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / 1_073_741_824)
    }

    /// macOS stops the fans completely when the Mac is cool, so 0 is normal.
    static func rpm(_ value: Double) -> String {
        value < 1 ? "Off" : "\(rpmNumber(value)) RPM"
    }

    static func rpmNumber(_ value: Double) -> String {
        value < 1 ? "Off" : Int(value.rounded()).formatted()
    }
}
