import CSensors
import Testing
@testable import MacThingz

struct TemperatureFinderTests {
    private func list(_ sensors: KeyValuePairs<String, Double>) -> [SensorReading] {
        sensors.map { SensorReading(title: $0.key, value: $0.value) }
    }

    @Test func prefersTheCores() {
        let smc = list(["TC10": 38, "Tc0a": 41, "Te04": 44, "Tg05": 45, "Tp02": 51, "Tp03": 0])
        #expect(TemperatureFinder.choose(smc: smc, hid: list(["PMU tdie1": 35])) == .smc(["Te04", "Tp02"]))
    }

    @Test func usesTheAreaAroundTheCoresNext() {
        // The 2020 M1 Mac mini has these.
        let smc = list(["TB0T": 29, "Tc0a": 41, "Tc0b": 42, "Tp01": 0, "Tp05": 0])
        #expect(TemperatureFinder.choose(smc: smc, hid: []) == .smc(["Tc0a", "Tc0b"]))
    }

    @Test func looksOutsideTheSMC() {
        let hid = list(["PMU tdie1": 35, "eACC MTR Temp Sensor0": 40, "pACC MTR Temp Sensor2": 47])
        #expect(TemperatureFinder.choose(smc: list(["TB0T": 29]), hid: hid) == .hid(["pACC MTR Temp", "eACC MTR Temp"]))
        #expect(TemperatureFinder.choose(smc: [], hid: list(["NAND CH0 temp": 31, "PMU tdie1": 35])) == .hid(["PMU tdie"]))
    }

    @Test func givesUpWithoutAnythingUseful() {
        #expect(TemperatureFinder.choose(smc: list(["TB0T": 29, "Tp01": 0]), hid: list(["als-temp": -1])) == nil)
    }
}
