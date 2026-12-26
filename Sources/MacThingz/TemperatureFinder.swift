import CSensors
import CSMC
import Darwin
import Foundation

/// Finds the CPU temperature on Macs whose sensors have other names than the ones Gizmo knows.
///
/// Apple names them differently per chip, and sometimes per model. This looks through the list the Mac
/// itself gives, once, and then keeps reading the sensors it chose.
struct TemperatureFinder {
    enum Source: Equatable {
        /// SMC keys.
        case smc([String])
        /// Sensors outside the SMC whose names start with one of these.
        case hid([String])
    }

    /// Seconds before looking again when nothing was found.
    private static let retryInterval: TimeInterval = 30

    private var source: Source?
    private var nextSearch: TimeInterval = 0

    /// Hottest CPU sensor in °C, or nil if this Mac doesn't tell.
    mutating func cpuTemperature() -> Double? {
        if let source, let temperature = Self.read(source) { return temperature }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextSearch else { return nil }
        nextSearch = now + Self.retryInterval
        source = Self.choose(smc: Self.scanSMC("T"), hid: Self.scanHID())
        return source.flatMap(Self.read)
    }

    /// In order of preference: the cores, the area around them, then the chip as a whole.
    static func choose(smc: [SensorReading], hid: [SensorReading]) -> Source? {
        // The second letter says which part of the chip: p and e are the performance and efficiency cores.
        // Capitals, such as in TC10, are sensors elsewhere in the Mac.
        for prefixes in [["Tp", "Te"], ["Tc"]] {
            let keys = smc.filter { key in isPossible(key.value) && prefixes.contains { key.title.hasPrefix($0) } }
            if !keys.isEmpty { return .smc(keys.map(\.title)) }
        }
        for prefixes in [["pACC MTR Temp", "eACC MTR Temp"], ["SOC MTR Temp"], ["PMU tdie"]] {
            if hid.contains(where: { sensor in isPossible(sensor.value) && prefixes.contains { sensor.title.hasPrefix($0) } }) {
                return .hid(prefixes)
            }
        }
        return nil
    }

    private static func read(_ source: Source) -> Double? {
        let values: [Double]
        switch source {
        case .smc(let keys):
            values = keys.compactMap { key in
                var value = 0.0
                return smc_read(key, &value) ? value : nil
            }
        case .hid(let prefixes):
            values = prefixes.map { sensors_hottest_hid($0) }
        }
        return values.filter(isPossible).max()
    }

    /// Sleeping cores can report nonsense such as 0.
    private static func isPossible(_ value: Double) -> Bool { value > 10 && value < 130 }

    // MARK: Lists

    static func scanSMC(_ first: Character) -> [SensorReading] {
        scan { sensors_scan_smc(CChar(first.asciiValue!), $0, $1) }
    }

    static func scanHID() -> [SensorReading] {
        scan { sensors_scan_hid($0, $1) }
    }

    private static func scan(_ fill: (UnsafeMutablePointer<SensorReading>, Int32) -> Int32) -> [SensorReading] {
        let capacity = 600
        return Array(unsafeUninitializedCapacity: capacity) { buffer, count in
            count = Int(fill(buffer.baseAddress!, Int32(capacity)))
        }
    }

    /// Everything needed to see why a Mac shows no temperature. Contains no personal details.
    static func report() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [UInt8](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)

        func lines(_ title: String, _ readings: [SensorReading]) -> String {
            let items = readings.map { "\($0.title) \($0.value.isNaN ? "?" : String(format: "%.1f", $0.value))\($0.format)" }
            return "\(title) (\(items.count)): " + items.joined(separator: ", ")
        }
        let smc = scanSMC("T"), hid = scanHID()
        return """
        Gizmo sensor report
        Mac: \(String(decoding: model.prefix { $0 != 0 }, as: UTF8.self)), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Chosen: \(choose(smc: smc, hid: hid).map { "\($0)" } ?? "nothing")
        \(lines("Fans", scanSMC("F")))
        \(lines("SMC", smc))
        \(lines("Other", hid))
        """
    }
}

extension SensorReading {
    var title: String { Self.text(name) }

    /// Only mentioned when it isn't the usual kind.
    fileprivate var format: String {
        let type = Self.text(type)
        return type.isEmpty || type == "flt " ? "" : " (\(type.trimmingCharacters(in: .whitespaces)))"
    }

    init(title: String, value: Double) {
        self.init()
        self.value = value
        withUnsafeMutableBytes(of: &name) { $0.copyBytes(from: title.utf8.prefix($0.count - 1)) }
    }

    /// C text of a fixed size arrives in Swift as a tuple.
    private static func text<Tuple>(_ tuple: Tuple) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
