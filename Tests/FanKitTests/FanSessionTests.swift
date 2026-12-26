import Testing
@testable import FanKit

struct FanSessionTests {
    let fans = SimulatedFans()

    private func manualSession(_ rpm: [Double] = [3000, 3000]) -> FanSession {
        let session = FanSession(hardware: fans)
        #expect(session.setManual(rpm, now: 0) == nil)
        return session
    }

    @Test func holdsTheRequestedSpeeds() {
        let session = manualSession([2500, 4000])
        #expect(fans.speeds == [2500, 4000])
        #expect(fans.manual == [true, true])
        session.setAutomatic()
        #expect(fans.manual == [false, false])
        #expect(session.targets == nil)
    }

    @Test func staysWithinEachFansLimits() {
        _ = manualSession([0, 99_999])
        #expect(fans.speeds == [1200, 6241])
    }

    @Test func rejectsRequestsThatDontFitTheFans() {
        let session = FanSession(hardware: fans)
        #expect(session.setManual([3000], now: 0) != nil)
        #expect(session.setManual([.nan, 3000], now: 0) != nil)
        #expect(fans.manual == [false, false])
    }

    /// Runs `count` checks at one temperature, two seconds apart, with the app still alive.
    private func run(_ session: FanSession, at temperature: Double, checks count: Int, from start: Double) {
        fans.temperature = temperature
        for step in 0..<count {
            session.appIsAlive(now: start + Double(step) * 2)
            session.check(now: start + Double(step) * 2)
        }
    }

    @Test func goesToFullSpeedWhenItStaysTooHot() {
        let session = manualSession([3500, 3800])
        run(session, at: 97, checks: 2, from: 0)
        #expect(fans.speeds == [3500, 3800])
        run(session, at: 97, checks: 1, from: 4)
        #expect(fans.speeds == [5779, 6241])
        #expect(fans.manual == [true, true])
        #expect(session.targets == [3500, 3800])
        #expect(session.note?.contains("95") == true)
    }

    @Test func returnsToTheChosenSpeedsOnceCool() {
        let session = manualSession([3500, 3800])
        run(session, at: 97, checks: 3, from: 0)
        // What full speed settles at under full load must not count as cooled down.
        run(session, at: 84, checks: 30, from: 6)
        #expect(fans.speeds == [5779, 6241])
        run(session, at: 70, checks: 4, from: 66)
        #expect(fans.speeds == [5779, 6241])
        run(session, at: 70, checks: 1, from: 74)
        #expect(fans.speeds == [3500, 3800])
        #expect(session.note == nil)
        // And it can happen again.
        run(session, at: 97, checks: 3, from: 76)
        #expect(fans.speeds == [5779, 6241])
    }

    @Test func aNewChoiceWaitsUntilItHasCooledDown() {
        let session = manualSession([3500, 3800])
        run(session, at: 97, checks: 3, from: 0)
        #expect(session.setManual([1500, 1500], now: 6) == nil)
        #expect(fans.speeds == [5779, 6241])
        #expect(session.note != nil)
        run(session, at: 60, checks: 5, from: 8)
        #expect(fans.speeds == [1500, 1500])
    }

    @Test func autoAndSafetyStillWorkAtFullSpeed() {
        let session = manualSession([3500, 3800])
        run(session, at: 97, checks: 3, from: 0)
        session.setAutomatic()
        #expect(fans.manual == [false, false])
        #expect(!session.isCoolingDown)

        #expect(session.setManual([3500, 3800], now: 10) == nil)
        #expect(fans.speeds == [3500, 3800])
        run(session, at: 97, checks: 3, from: 10)
        session.check(now: 30) // the app has gone quiet
        #expect(session.targets == nil)
        #expect(fans.manual == [false, false])
    }

    @Test func restoresFullSpeedAfterSleepWhileHot() {
        let session = manualSession([3500, 3800])
        run(session, at: 97, checks: 3, from: 0)
        fans.manual = [false, false]
        fans.speeds = [0, 0]
        run(session, at: 90, checks: 1, from: 6)
        #expect(fans.speeds == [5779, 6241])
    }

    @Test func ignoresAShortTemperatureSpike() {
        let session = manualSession()
        for (time, temperature) in [97.0, 97, 80, 97, 97].enumerated() {
            fans.temperature = temperature
            session.check(now: Double(time))
        }
        #expect(session.targets != nil)
    }

    @Test func keepsFullSpeedEvenWhenHot() {
        let session = manualSession([99_999, 99_999])
        fans.temperature = 100
        for time in 1...5 { session.check(now: Double(time)) }
        #expect(session.targets != nil)
    }

    @Test func handsBackWhenTheTemperatureIsUnknown() {
        let session = manualSession()
        fans.temperature = nil
        for time in 1...3 { session.check(now: Double(time)) }
        #expect(session.targets == nil)
    }

    @Test func handsBackWhenTheAppGoesQuiet() {
        let session = manualSession()
        session.appIsAlive(now: 5)
        session.check(now: 14)
        #expect(session.targets != nil)
        session.check(now: 16)
        #expect(session.targets == nil)
        #expect(fans.manual == [false, false])
    }

    @Test func restoresTheSpeedsAfterSleep() {
        let session = manualSession()
        fans.manual = [false, false]
        session.check(now: 1)
        #expect(fans.manual == [true, true])
        session.check(now: 2)
        #expect(session.targets == [3000, 3000])
    }

    @Test func givesUpWhenMacOSKeepsTakingOver() {
        let session = manualSession()
        for time in 1...3 {
            fans.manual = [false, false]
            session.check(now: Double(time))
        }
        #expect(session.targets == nil)
    }

    @Test func keepsTryingToHandBackAfterAFailure() {
        let session = manualSession()
        fans.problem = "refused"
        session.setAutomatic()
        #expect(session.releasePending)
        #expect(fans.manual == [true, true])
        fans.problem = nil
        session.check(now: 1)
        #expect(!session.releasePending)
        #expect(fans.manual == [false, false])
    }
}
