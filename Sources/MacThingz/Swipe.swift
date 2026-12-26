import AppKit
import SwiftUI

/// Turns two-finger scrolling into at most one left or right swipe per gesture.
struct SwipeDetector {
    enum Direction { case left, right }

    private static let threshold = 25.0

    private var x = 0.0
    private var y = 0.0
    private var isTracking = false

    /// `isNatural` is the macOS "natural scrolling" setting. It flips the numbers, but a swipe
    /// should follow the fingers either way.
    mutating func feed(phase: NSEvent.Phase, deltaX: Double, deltaY: Double, isNatural: Bool) -> Direction? {
        if phase.contains(.began) {
            x = 0
            y = 0
            isTracking = true
        }
        guard isTracking else { return nil }
        if phase.contains(.ended) || phase.contains(.cancelled) { isTracking = false }

        x += isNatural ? deltaX : -deltaX
        y += deltaY
        guard abs(x) >= Self.threshold, abs(x) > abs(y) * 1.5 else { return nil }
        isTracking = false
        return x > 0 ? .right : .left
    }
}

extension View {
    /// Calls `action` when two fingers swipe sideways over this view.
    func onSwipe(_ action: @escaping (SwipeDetector.Direction) -> Void) -> some View {
        background(SwipeArea(action: action))
    }
}

private struct SwipeArea: NSViewRepresentable {
    let action: (SwipeDetector.Direction) -> Void

    func makeNSView(context: Context) -> SwipeAreaView { SwipeAreaView() }
    func updateNSView(_ view: SwipeAreaView, context: Context) { view.action = action }
}

private final class SwipeAreaView: NSView {
    var action: (SwipeDetector.Direction) -> Void = { _ in }
    private var detector = SwipeDetector()
    private var monitor: Any?

    // Never in the way of clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        guard event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if let direction = detector.feed(phase: event.phase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                                         isNatural: event.isDirectionInvertedFromDevice) {
            action(direction)
        }
    }
}
