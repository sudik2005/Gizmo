import AppKit
import SwiftUI

/// Borderless window that is allowed to sit on top of the menu bar and notch.
private final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
    }

    /// A real notch is there in full screen too. A drawn one would cover part of a film, so it stays away.
    func setShowsInFullScreen(_ shows: Bool) {
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, shows ? .fullScreenAuxiliary : .fullScreenNone]
    }

    /// Only while naming a preset, so clicking anything else never takes the keyboard from the app in front.
    var acceptsTyping = false
    var onLosingKeyboard: () -> Void = {}

    override var canBecomeKey: Bool { acceptsTyping }

    override func resignKey() {
        super.resignKey()
        onLosingKeyboard()
    }

    // Without this, macOS pushes the window down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Places the panel on the notch and opens or closes it as the mouse comes and goes.
@MainActor
final class NotchController {
    private let state = NotchState()
    private let stats: StatsStore
    private let fanControl: FanControl
    private let presets: FanPresets
    private let spotify: SpotifyController
    private let clipboard: ClipboardHistory
    private let panel = NotchPanel()
    private let container: NotchContainer
    private var pendingChange: Task<Void, Never>?
    private var settle: Task<Void, Never>?

    private static let openDelay = Duration.milliseconds(60)    // ignore the mouse just passing by
    private static let closeDelay = Duration.milliseconds(200)  // forgive slipping off the edge
    private static let animationTime = Duration.milliseconds(450)

    init(stats: StatsStore, fanControl: FanControl, presets: FanPresets, spotify: SpotifyController, clipboard: ClipboardHistory) {
        self.stats = stats
        self.fanControl = fanControl
        self.presets = presets
        self.spotify = spotify
        self.clipboard = clipboard
        container = NotchContainer(closed: ClosedNumbers(state: state, stats: stats),
                                   open: OpenPanel(state: state, stats: stats, fanControl: fanControl, presets: presets,
                                                   spotify: spotify, clipboard: clipboard,
                                                   quit: { NSApp.terminate(nil) }))
        container.onHoverChange = { [weak self] in self?.hoverChanged() }
        panel.contentView = container
        state.onTypingChange = { [weak self] in self?.typingChanged() }
        panel.onLosingKeyboard = { [weak self] in self?.state.setTyping(false) }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    func show() {
        place()
        panel.orderFrontRegardless()
        container.prepare()
    }

    #if DEBUG
    /// What macOS really shows in the window, also in the middle of a movement. An app may always do this
    /// with its own windows. The function has no Swift version any more, hence the lookup by name.
    private static func picture(of window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let onlyThisWindow: UInt32 = 1 << 3, tight: UInt32 = 1 << 0
        return unsafeBitCast(symbol, to: Capture.self)(.null, onlyThisWindow, UInt32(window.windowNumber), tight)?.takeRetainedValue()
    }

    /// Whether the wave on the Spotify line is really moving on screen.
    private func waveMoves() async -> Bool {
        func offset(in layer: CALayer?) -> CGFloat? {
            guard let layer else { return nil }
            if layer.animation(forKey: "slide") != nil { return layer.presentation()?.affineTransform().tx }
            return (layer.sublayers ?? []).lazy.compactMap { offset(in: $0) }.first
        }
        let before = offset(in: container.layer)
        try? await Task.sleep(for: .milliseconds(300))
        guard let before, let after = offset(in: container.layer) else { return false }
        return before != after
    }

    /// Sends a two-finger swipe over the Fans tile through the app's normal event handling.
    private func sendSwipe(deltaX: Double) {
        for phase in [NSEvent.Phase.began, .changed, .changed, .ended] {
            let event = DemoScrollEvent()
            event.demoWindow = panel
            event.demoLocation = NSPoint(x: panel.frame.width / 2 + 100, y: 140)
            event.demoPhase = phase
            event.demoDeltaX = deltaX
            NSApp.sendEvent(event)
        }
    }

    /// Ignores the real mouse during the demo.
    private var isDemo = false

    /// `MacThingz --demo <folder>` opens the panel without the mouse, saves a picture of it as it is
    /// now and with sample data, then closes it and quits.
    func runDemo(savingTo folder: String) async {
        func save(_ name: String) {
            guard let image = Self.picture(of: panel) else { return print(name, "no picture") }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("live-\(name).png"))
            print(name, "frame \(panel.frame)")
        }
        var moments = 0
        isDemo = true
        setOpen(true)
        try? await Task.sleep(for: .seconds(2))
        save("open")
        spotify.setActive(false)
        spotify.showSample()
        clipboard.showSample()
        if !Edition.isShared { fanControl.showSample(manual: true) }
        try? await Task.sleep(for: .seconds(1))
        save("sample")
        for playing in [true, false] {
            spotify.showSample(playing: playing)
            try? await Task.sleep(for: .seconds(1))
            let before = clock()
            try? await Task.sleep(for: .seconds(3))
            let percent = Double(clock() - before) * 100 / (3 * Double(CLOCKS_PER_SEC))
            print(playing ? "playing" : "paused", String(format: "%.1f%% of a core,", percent),
                  "visible \(panel.occlusionState.contains(.visible)), at \(Int(Date().timeIntervalSince1970))")
            print("  wave moves: \(await waveMoves())")
            fflush(stdout)
        }
        spotify.showSample()

        // Type a preset name the way a person would, then press Return.
        presets.save(name: "Quiet", speeds: [1500, 1500])
        presets.save(name: "Gaming", speeds: [3000, 4200])
        for (fingers, name) in [(-20, "left"), (20, "right"), (-20, "left")] {
            sendSwipe(deltaX: Double(fingers))
            try? await Task.sleep(for: .milliseconds(500))
            print("swiped \(name): showing \(state.fansPage)")
        }
        save("presets")
        state.setTyping(true)
        try? await Task.sleep(for: .milliseconds(200))
        let field = panel.firstResponder as? NSTextView
        field?.insertText("Movie night", replacementRange: NSRange(location: NSNotFound, length: 0))
        try? await Task.sleep(for: .milliseconds(100))
        save("naming")
        print("typing: has keyboard \(panel.isKeyWindow), field found \(field != nil)")
        field?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try? await Task.sleep(for: .milliseconds(200))
        print("after Return: has keyboard \(panel.isKeyWindow), presets \(presets.all.map(\.name))")
        print("wave moves after naming: \(await waveMoves())")
        presets.all.forEach(presets.remove)
        setOpen(false)
        try? await Task.sleep(for: .seconds(1))
        save("closed")

        // Halfway through opening and closing, and turning around in the middle.
        for (step, wait) in [(true, 60), (true, 70), (false, 60), (false, 70), (true, 60), (false, 40), (true, 600)] {
            setOpen(step)
            try? await Task.sleep(for: .milliseconds(wait))
            moments += 1
            save("moving-\(moments)-\(step ? "opening" : "closing")")
        }
        setOpen(false)
        try? await Task.sleep(for: .seconds(1))
        save("closed-again")
        NSApp.terminate(nil)
    }
    #endif

    #if DEBUG
    /// `MacThingz --bench` opens and closes the panel a few times and reports how smoothly it went.
    func runBenchmark() async {
        isDemo = true
        clipboard.showSample()
        let timer = FrameTimer()
        try? await Task.sleep(for: .seconds(2))
        timer.start(on: container)
        for round in 1...6 {
            for open in [true, false] {
                timer.reset()
                let start = CACurrentMediaTime()
                setOpen(open)
                let call = (CACurrentMediaTime() - start) * 1000
                try? await Task.sleep(for: .milliseconds(700))
                print(round, open ? "open " : "close", String(format: "setOpen %5.1f ms |", call), timer.report)
            }
        }
        // The panel just sitting open, then swiping between the fan pages.
        setOpen(true)
        spotify.setActive(false)
        spotify.showSample()
        try? await Task.sleep(for: .seconds(2))
        timer.reset()
        var before = clock()
        try? await Task.sleep(for: .seconds(6))
        print("left open", String(format: "%.1f%% of a core |", Double(clock() - before) * 100 / (6 * Double(CLOCKS_PER_SEC))), timer.report)
        for page in [NotchState.FansPage.presets, .sliders, .presets, .sliders] {
            timer.reset()
            state.show(page)
            try? await Task.sleep(for: .milliseconds(600))
            print("swipe to \(page) |", timer.report)
        }
        setOpen(false)
        try? await Task.sleep(for: .seconds(2))
        timer.reset()
        timer.stop()
        before = clock()
        try? await Task.sleep(for: .seconds(8))
        print("closed", String(format: "%.2f%% of a core", Double(clock() - before) * 100 / (8 * Double(CLOCKS_PER_SEC))))
        NSApp.terminate(nil)
    }
    #endif

    /// The built-in display if it's on, otherwise the main one (for example with the lid closed).
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private func place() {
        guard let screen else { return }
        var pretendsNoNotch = false
        #if DEBUG
        pretendsNoNotch = CommandLine.arguments.contains("--no-notch")
        #endif
        if !pretendsNoNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            state.isDrawn = false
            state.notchSize = CGSize(width: screen.frame.width - left.width - right.width,
                                     height: screen.safeAreaInsets.top)
        } else {
            // As tall as the menu bar, which ends in a line one point thick. It has no height while it hides itself.
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY - 1
            state.isDrawn = true
            state.notchSize = CGSize(width: NotchState.drawnWidth, height: menuBar >= 22 && !pretendsNoNotch ? menuBar : 24)
        }
        panel.setShowsInFullScreen(!state.isDrawn)
        container.setClosed(size: state.closedSize, showsNumbers: state.showsNumbers)
        resizePanel()
    }

    /// The window is only ever as big as what it shows, so it never blocks clicks around it.
    private func resizePanel() {
        guard let screen else { return }
        let size = state.isOpen ? NotchState.openSize : state.closedSize
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                           width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    private var mouseIsInside: Bool {
        // The top row of pixels counts as outside the frame, so reach one point past it.
        var area = panel.frame
        area.size.height += 1
        return area.contains(NSEvent.mouseLocation)
    }

    private func typingChanged() {
        panel.acceptsTyping = state.isTyping
        if state.isTyping {
            panel.makeKey()
        } else {
            // Leaving the screen for a moment gives the keyboard back to the app in front.
            if panel.isKeyWindow {
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
            hoverChanged()
        }
    }

    private func hoverChanged() {
        #if DEBUG
        if isDemo { return }
        #endif
        pendingChange?.cancel()
        let shouldOpen = mouseIsInside
        guard shouldOpen != state.isOpen, shouldOpen || !state.isTyping else { return }
        pendingChange = Task { [weak self] in
            try? await Task.sleep(for: shouldOpen ? Self.openDelay : Self.closeDelay)
            // Don't close in the middle of dragging a slider.
            while !shouldOpen, !Task.isCancelled, NSEvent.pressedMouseButtons != 0 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, let self, self.mouseIsInside == shouldOpen,
                  shouldOpen || !self.state.isTyping else { return }
            self.setOpen(shouldOpen)
        }
    }

    private func setOpen(_ open: Bool) {
        guard open != state.isOpen else { return }
        settle?.cancel()
        state.isOpen = open
        // The numbers may have been switched on or off while the panel was open.
        container.setClosed(size: state.closedSize, showsNumbers: state.showsNumbers)
        if open { resizePanel() }
        container.animate(open: open)
        // Send the movement to the screen first; everything below may take its time.
        CATransaction.flush()

        stats.isPanelOpen = open
        spotify.setActive(open)
        if open { fanControl.refreshSetup() }

        settle = Task { [weak self] in
            try? await Task.sleep(for: Self.animationTime)
            guard !Task.isCancelled, let self else { return }
            self.container.finish()
            // The window stays large until the closing movement has finished.
            if !open {
                self.resizePanel()
                self.hoverChanged()
            }
        }
    }
}

#if DEBUG
/// Stands in for a trackpad event, because macOS doesn't let an app make real ones for its own window.
private final class DemoScrollEvent: NSEvent {
    var demoWindow: NSWindow?
    var demoLocation = NSPoint.zero
    var demoPhase = NSEvent.Phase()
    var demoDeltaX = 0.0

    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { demoWindow }
    override var locationInWindow: NSPoint { demoLocation }
    override var phase: NSEvent.Phase { demoPhase }
    override var momentumPhase: NSEvent.Phase { [] }
    override var scrollingDeltaX: CGFloat { demoDeltaX }
    override var scrollingDeltaY: CGFloat { 0 }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var isDirectionInvertedFromDevice: Bool { true }
}
#endif
