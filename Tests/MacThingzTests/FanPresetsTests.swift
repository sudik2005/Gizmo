import AppKit
import Testing
@testable import MacThingz

@MainActor
struct FanPresetsTests {
    let suite = "macthingz-tests-\(UUID().uuidString)"

    private func withPresets(_ test: (FanPresets, UserDefaults) throws -> Void) throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try test(FanPresets(defaults: defaults), defaults)
    }

    @Test func surviveARestart() throws {
        try withPresets { presets, defaults in
            presets.save(name: "  Quiet ", speeds: [1500.4, 1600])
            presets.save(name: "Gaming", speeds: [5000, 5500])
            let reopened = FanPresets(defaults: defaults)
            #expect(reopened.all == presets.all)
            #expect(reopened.all.map(\.name) == ["Quiet", "Gaming"])
            #expect(reopened.all.first?.speeds == [1500, 1600])
        }
    }

    @Test func sameNameUpdatesThePreset() throws {
        try withPresets { presets, _ in
            presets.save(name: "Quiet", speeds: [1500, 1500])
            presets.save(name: "quiet", speeds: [1800, 1800])
            #expect(presets.all.count == 1)
            #expect(presets.all.first?.speeds == [1800, 1800])
        }
    }

    @Test func emptyNameGetsANumber() throws {
        try withPresets { presets, _ in
            presets.save(name: " ", speeds: [1500, 1500])
            #expect(presets.all.first?.name == "Preset 1")
        }
    }

    @Test func removes() throws {
        try withPresets { presets, defaults in
            presets.save(name: "Quiet", speeds: [1500, 1500])
            presets.remove(try #require(presets.all.first))
            #expect(presets.all.isEmpty)
            #expect(FanPresets(defaults: defaults).all.isEmpty)
        }
    }
}

struct SwipeDetectorTests {
    /// Feeds one gesture made of equal steps and returns every swipe it caused.
    private func swipes(x: Double, y: Double = 0, steps: Int = 10, isNatural: Bool = true) -> [SwipeDetector.Direction] {
        var detector = SwipeDetector()
        return (0...steps).compactMap { step in
            detector.feed(phase: step == 0 ? .began : step == steps ? .ended : .changed,
                          deltaX: x, deltaY: y, isNatural: isNatural)
        }
    }

    @Test func swipesOncePerGesture() {
        #expect(swipes(x: 20) == [.right])
        #expect(swipes(x: -20) == [.left])
    }

    @Test func followsTheFingersWithoutNaturalScrolling() {
        #expect(swipes(x: -20, isNatural: false) == [.right])
    }

    @Test func ignoresSmallAndVerticalMovement() {
        #expect(swipes(x: 1).isEmpty)
        #expect(swipes(x: 5, y: 20).isEmpty)
    }

    @Test func ignoresTheCoastingAfterASwipe() {
        var detector = SwipeDetector()
        #expect(detector.feed(phase: [], deltaX: 200, deltaY: 0, isNatural: true) == nil)
    }
}
