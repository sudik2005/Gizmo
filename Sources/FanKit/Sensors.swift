import CSMC

public struct Fan: Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let rpm: Double
    public let minimum: Double
    public let maximum: Double

    public init(id: Int, name: String, rpm: Double, minimum: Double, maximum: Double) {
        self.id = id
        self.name = name
        self.rpm = rpm
        self.minimum = minimum
        self.maximum = maximum
    }

    /// Share of the fan's top speed, from 0 (stopped) to 1.
    public var fraction: Double { maximum > 0 ? min(max(rpm / maximum, 0), 1) : 0 }
}

/// Temperatures and fan speeds from the SMC. Reading only: nothing here can change a fan.
public struct SensorReader: Sendable {
    // Core sensors on the M1 Pro, confirmed on this Mac by comparing idle and full load.
    private static let cpuKeys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T", "Tp0X", "Tp0b"]
    private static let gpuKeys = ["Tg05", "Tg0D"]

    public init() {}

    /// Temperature of the hottest CPU core, in °C.
    public func cpuTemperature() -> Double? { hottest(Self.cpuKeys) }

    /// Temperature of the hottest GPU sensor, in °C.
    public func gpuTemperature() -> Double? { hottest(Self.gpuKeys) }

    public func fans() -> [Fan] {
        let count = Int(value("FNum") ?? 0)
        return (0..<count).compactMap { index in
            guard let rpm = value("F\(index)Ac"),
                  let minimum = value("F\(index)Mn"),
                  let maximum = value("F\(index)Mx") else { return nil }
            let name = count == 2 ? ["Left", "Right"][index] : "Fan \(index + 1)"
            return Fan(id: index, name: name, rpm: rpm, minimum: minimum, maximum: maximum)
        }
    }

    /// Whether the fan is under manual control, by this app or any other.
    public func isManual(fan index: Int) -> Bool? { value("F\(index)Md").map { $0 == 1 } }

    private func hottest(_ keys: [String]) -> Double? {
        // Sleeping cores can report nonsense such as 0, so ignore impossible values.
        keys.compactMap(value).filter { $0 > 10 && $0 < 130 }.max()
    }

    private func value(_ key: String) -> Double? {
        var result = 0.0
        return smc_read(key, &result) ? result : nil
    }
}
