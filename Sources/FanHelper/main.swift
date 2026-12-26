// Runs as root in the background and is the only part of Gizmo that can change a fan.
// launchd starts it when the app asks for manual control, and it quits once it isn't needed.
import CSMC
import FanKit
import Foundation

/// The real fans.
struct SMCFans: FanHardware {
    private let sensors = SensorReader()

    func fans() -> [Fan] { sensors.fans() }

    func hottestTemperature() -> Double? {
        [sensors.cpuTemperature(), sensors.gpuTemperature()].compactMap(\.self).max()
    }

    func isManual(fan index: Int) -> Bool? { sensors.isManual(fan: index) }

    func setManual(fan index: Int, rpm: Double) -> String? {
        write("F\(index)Md", 1) ?? write("F\(index)Tg", rpm)
    }

    func setAutomatic(fan index: Int) -> String? { write("F\(index)Md", 0) }

    private func write(_ key: String, _ value: Double) -> String? {
        let code = smc_write(key, value)
        return code == 0 ? nil : "The fans refused the change (\(key), code \(String(UInt32(bitPattern: code), radix: 16)))"
    }
}

/// Every property is only touched on `queue`, which makes sharing this between threads safe.
final class HelperService: NSObject, NSXPCListenerDelegate, FanHelperProtocol, @unchecked Sendable {
    private static let checkInterval: TimeInterval = 2
    private static let idleChecksBeforeQuitting = 15

    /// Exists while the fans are under manual control. If the helper is killed, the next one
    /// finds this file and knows it has to hand the fans back.
    private let marker: URL
    private let allowedUser: uid_t
    private let session: FanSession
    private let queue = DispatchQueue(label: "fan-helper")
    private var timer: DispatchSourceTimer?
    private var stopSignals: [DispatchSourceSignal] = []
    private var connections = 0
    private var idleChecks = 0

    init(allowedUser: uid_t, hardware: FanHardware, marker: URL) {
        self.allowedUser = allowedUser
        self.marker = marker
        session = FanSession(hardware: hardware)
    }

    func start() {
        queue.sync {
            if FileManager.default.fileExists(atPath: marker.path) { release() }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.checkInterval, repeating: Self.checkInterval)
            timer.setEventHandler { [self] in check() }
            timer.resume()
            self.timer = timer

            stopSignals = [SIGTERM, SIGINT].map { number in
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
                source.setEventHandler { [self] in
                    release()
                    exit(0)
                }
                source.resume()
                return source
            }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Only the person who installed the helper may use it.
        guard connection.effectiveUserIdentifier == allowedUser else { return false }
        connection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        connection.exportedObject = self
        // Fires when the app quits, crashes or switches back to Auto.
        connection.invalidationHandler = { [self] in
            queue.async { [self] in
                connections -= 1
                if connections == 0 { release() }
            }
        }
        queue.sync { connections += 1 }
        connection.resume()
        return true
    }

    func setManual(_ rpm: [Double], reply: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            // Before the fans change, so a crash in between is still cleaned up.
            FileManager.default.createFile(atPath: marker.path, contents: nil)
            let problem = session.setManual(rpm, now: Self.now)
            updateMarker()
            reply(problem)
        }
    }

    func setAutomatic(reply: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            release()
            reply(session.releasePending ? "Couldn't hand the fans back, still trying" : nil)
        }
    }

    func status(reply: @escaping @Sendable (Bool, String?) -> Void) {
        queue.async { [self] in
            session.appIsAlive(now: Self.now)
            reply(session.targets != nil, session.note)
        }
    }

    private func check() {
        session.check(now: Self.now)
        updateMarker()

        let isIdle = connections == 0 && session.targets == nil && !session.releasePending
        idleChecks = isIdle ? idleChecks + 1 : 0
        if idleChecks >= Self.idleChecksBeforeQuitting { exit(0) }
    }

    private func release() {
        session.setAutomatic()
        updateMarker()
    }

    private func updateMarker() {
        if session.targets == nil && !session.releasePending {
            try? FileManager.default.removeItem(at: marker)
        }
    }

    /// Doesn't advance during sleep, so waking up never looks like the app went quiet.
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

let arguments = CommandLine.arguments
guard arguments.count > 1, let user = uid_t(arguments[1]) else {
    FileHandle.standardError.write(Data("usage: fanhelper <user id>\n".utf8))
    exit(64)
}

var hardware: FanHardware = SMCFans()
var serviceName = FanHelperInfo.serviceName
var marker = URL(fileURLWithPath: "/var/run/\(FanHelperInfo.serviceName).manual")
#if DEBUG
// `fanhelper <user id> --simulate <folder>` uses pretend fans and a separate service name.
if arguments.count > 3, arguments[2] == "--simulate" {
    let simulated = SimulatedFans()
    simulated.log = { print($0); fflush(stdout) }
    simulated.temperatureFile = URL(fileURLWithPath: arguments[3]).appendingPathComponent("temperature")
    hardware = simulated
    serviceName += ".test"
    marker = URL(fileURLWithPath: arguments[3]).appendingPathComponent("manual.marker")
}
#endif

let service = HelperService(allowedUser: user, hardware: hardware, marker: marker)
service.start()
let listener = NSXPCListener(machServiceName: serviceName)
listener.delegate = service
listener.resume()
dispatchMain()
