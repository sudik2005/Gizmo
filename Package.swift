// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacThingz",
    platforms: [.macOS(.v15)],
    targets: [
        // Small C layer for the SMC, the chip that owns fans and temperature sensors.
        // It is C because the kernel expects an exact C struct layout.
        .target(name: "CSMC", linkerSettings: [.linkedFramework("IOKit")]),
        // Looks through every temperature sensor, for Macs whose sensors have other names. Separate from
        // CSMC, so changing it leaves the fan helper as it is and nobody has to install that again.
        .target(name: "CSensors", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        // Sensors, plus the rules that keep manual fan control safe.
        .target(name: "FanKit", dependencies: ["CSMC"]),
        // Runs as root, because macOS only lets root change fan speeds.
        .executableTarget(name: "FanHelper", dependencies: ["FanKit", "CSMC"]),
        // The app itself. Never runs as root.
        .executableTarget(name: "MacThingz", dependencies: ["FanKit", "CSMC", "CSensors"]),
        .testTarget(name: "FanKitTests", dependencies: ["FanKit"]),
        .testTarget(name: "MacThingzTests", dependencies: ["MacThingz", "CSensors"]),
    ]
)
