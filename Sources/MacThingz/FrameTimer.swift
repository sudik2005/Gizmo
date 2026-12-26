#if DEBUG
import AppKit
import QuartzCore

/// Measures how long the main thread is busy at a time, and how evenly it gets to draw frames.
@MainActor
final class FrameTimer: NSObject {
    private var observers: [CFRunLoopObserver] = []
    private var link: CADisplayLink?
    private var wokeUp = CACurrentMediaTime()
    private(set) var busy: [Double] = []
    private(set) var gaps: [Double] = []
    private var lastTick: Double?

    func start(on view: NSView) {
        func observe(_ activity: CFRunLoopActivity, order: CFIndex, _ action: @escaping @MainActor (FrameTimer) -> Void) {
            let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { [weak self] _, _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }!
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }
        observe(.afterWaiting, order: .min) { $0.wokeUp = CACurrentMediaTime() }
        observe(.beforeWaiting, order: .max) { $0.busy.append((CACurrentMediaTime() - $0.wokeUp) * 1000) }
        link = view.displayLink(target: self, selector: #selector(tick))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
        reset()
    }

    func reset() {
        busy = []
        gaps = []
        lastTick = nil
        wokeUp = CACurrentMediaTime()
    }

    func stop() {
        observers.forEach { CFRunLoopObserverInvalidate($0) }
        link?.invalidate()
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        if let lastTick { gaps.append((now - lastTick) * 1000) }
        lastTick = now
    }

    var report: String {
        let sorted = gaps.sorted()
        let normal = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let late = gaps.filter { $0 > normal * 1.5 }
        return String(format: "longest block %5.1f ms | main thread busy %4.0f ms | frame %4.1f ms, %2d late, worst gap %5.1f ms",
                      busy.max() ?? 0, busy.reduce(0, +), normal, late.count, gaps.max() ?? 0)
    }
}
#endif
