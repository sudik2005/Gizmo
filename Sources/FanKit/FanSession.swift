import Foundation

/// What the safety rules need from the fans. The helper uses the real ones, tests use pretend ones.
public protocol FanHardware {
    func fans() -> [Fan]
    func hottestTemperature() -> Double?
    func isManual(fan index: Int) -> Bool?
    /// Both return nil on success, or a description of the problem.
    func setManual(fan index: Int, rpm: Double) -> String?
    func setAutomatic(fan index: Int) -> String?
}

/// Manual fan control with its safety rules.
///
/// When the Mac gets too hot, the fans go to full speed until it has cooled down, then return to
/// the chosen speeds. They are not handed to macOS for that, because it allows higher temperatures
/// and often picks a slower speed than the one that was chosen.
///
/// The fans do go back to macOS when:
/// - the temperature can't be read,
/// - the app goes quiet, or
/// - macOS keeps taking the fans back.
///
/// Not thread-safe: the helper calls it from a single queue.
public final class FanSession {
    public static let heatLimit = 95.0
    /// Cool enough to return to the chosen speeds. Full speed under full load settles around 84°C on
    /// this Mac, so staying well below that keeps the fans from switching back and forth.
    public static let coolLimit = 75.0
    /// Bad readings in a row before acting, so one spike doesn't end manual control.
    static let badReadingLimit = 3
    /// Cool readings in a row before slowing down again, so a short pause in the work doesn't count.
    static let coolReadingLimit = 5
    /// Seconds without a word from the app before assuming it is gone or frozen.
    static let silenceLimit: TimeInterval = 10

    /// Chosen speeds, one per fan, or nil while macOS is in charge.
    public private(set) var targets: [Double]?
    /// True while the fans run at full speed because of the heat, instead of at the chosen speeds.
    public private(set) var isCoolingDown = false
    /// Something the person should know: the fans are at full speed, or why manual control ended.
    public private(set) var note: String?
    /// True if handing the fans back failed; `check` keeps retrying.
    public private(set) var releasePending = false

    private let hardware: FanHardware
    private var lastContact: TimeInterval = 0
    private var fullSpeed: [Double] = []
    private var hotReadings = 0
    private var coolReadings = 0
    private var missingReadings = 0
    private var takenBack = 0

    public init(hardware: FanHardware) {
        self.hardware = hardware
    }

    /// Returns a problem, or nil if every fan accepted its speed.
    public func setManual(_ rpm: [Double], now: TimeInterval) -> String? {
        let fans = hardware.fans()
        guard !fans.isEmpty, rpm.count == fans.count, rpm.allSatisfy(\.isFinite) else {
            return "The request didn't match this Mac's fans"
        }
        if targets == nil {
            hotReadings = 0
            missingReadings = 0
            takenBack = 0
        }
        lastContact = now
        releasePending = false
        if !isCoolingDown { note = nil }

        // Never slower or faster than the fan is built for.
        let speeds = zip(rpm, fans).map { min(max($0, $1.minimum), $1.maximum) }
        targets = speeds
        fullSpeed = fans.map(\.maximum)
        // While it's too hot, a new choice only takes effect after cooling down.
        if let problem = apply(isCoolingDown ? fullSpeed : speeds) {
            release(because: nil)
            return problem
        }
        return nil
    }

    public func setAutomatic() {
        release(because: nil)
    }

    public func appIsAlive(now: TimeInterval) {
        lastContact = now
    }

    /// Runs every couple of seconds.
    public func check(now: TimeInterval) {
        guard let targets else {
            if releasePending { release(because: note) }
            return
        }
        if now - lastContact > Self.silenceLimit {
            return release(because: "Back to Auto: the app stopped responding")
        }

        if let temperature = hardware.hottestTemperature() {
            missingReadings = 0
            hotReadings = temperature >= Self.heatLimit ? hotReadings + 1 : 0
            coolReadings = temperature <= Self.coolLimit ? coolReadings + 1 : 0
        } else {
            missingReadings += 1
        }
        if missingReadings >= Self.badReadingLimit {
            return release(because: "Back to Auto: can't read the temperature")
        }
        if !isCoolingDown && hotReadings >= Self.badReadingLimit && targets != fullSpeed {
            isCoolingDown = true
            note = "Over \(Int(Self.heatLimit))°C: full speed"
            return hold(fullSpeed)
        }
        if isCoolingDown && coolReadings >= Self.coolReadingLimit {
            isCoolingDown = false
            note = nil
            return hold(targets)
        }

        // Waking from sleep resets the fans, so put the speeds back when that happens.
        if targets.indices.contains(where: { hardware.isManual(fan: $0) == false }) {
            takenBack += 1
            if takenBack >= Self.badReadingLimit {
                release(because: "Back to Auto: macOS keeps taking over")
            } else {
                hold(isCoolingDown ? fullSpeed : targets)
            }
        } else {
            takenBack = 0
        }
    }

    private func hold(_ speeds: [Double]) {
        if let problem = apply(speeds) { release(because: problem) }
    }

    private func apply(_ speeds: [Double]) -> String? {
        for (index, rpm) in speeds.enumerated() {
            if let problem = hardware.setManual(fan: index, rpm: rpm) { return problem }
        }
        return nil
    }

    private func release(because reason: String?) {
        // Fans we control still count if reading the list fails right now.
        let count = max(targets?.count ?? 0, hardware.fans().count)
        targets = nil
        isCoolingDown = false
        note = reason
        // Try every fan, even if one fails.
        let problems = (0..<count).compactMap { hardware.setAutomatic(fan: $0) }
        releasePending = count == 0 || !problems.isEmpty
    }
}

#if DEBUG
/// Pretend fans for tests, so nothing touches the real ones.
public final class SimulatedFans: FanHardware {
    public var temperature: Double? = 50
    public var speeds: [Double] = [0, 0]
    public var manual = [false, false]
    public var problem: String?
    /// If set, the temperature is read from this file, so it can be changed from outside.
    public var temperatureFile: URL?
    public var log: (String) -> Void = { _ in }

    public init() {}

    public func fans() -> [Fan] {
        [Fan(id: 0, name: "Left", rpm: speeds[0], minimum: 1200, maximum: 5779),
         Fan(id: 1, name: "Right", rpm: speeds[1], minimum: 1200, maximum: 6241)]
    }

    public func hottestTemperature() -> Double? {
        guard let temperatureFile, let text = try? String(contentsOf: temperatureFile, encoding: .utf8) else { return temperature }
        return Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    public func isManual(fan index: Int) -> Bool? { manual[index] }

    public func setManual(fan index: Int, rpm: Double) -> String? {
        if let problem { return problem }
        manual[index] = true
        speeds[index] = rpm
        log("fan \(index) manual \(Int(rpm))")
        return nil
    }

    public func setAutomatic(fan index: Int) -> String? {
        if let problem { return problem }
        manual[index] = false
        speeds[index] = 0
        log("fan \(index) automatic")
        return nil
    }
}
#endif
