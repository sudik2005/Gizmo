import AppKit
import QuartzCore
import SwiftUI

/// SwiftUI content whose buttons work on the first click, while another app is in front.
final class PageHostingView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension CASpringAnimation {
    /// A spring without bounce, drawn as often as the screen allows.
    static func smooth(_ keyPath: String, from: Any?, to: Any?, duration: Double) -> CASpringAnimation {
        let animation = CASpringAnimation(perceptualDuration: duration, bounce: 0)
        animation.keyPath = keyPath
        animation.fromValue = from
        animation.toValue = to
        animation.duration = animation.settlingDuration
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        return animation
    }
}

/// The black shape hanging from the top of the screen, with the closed numbers and the open panel inside it.
///
/// Both are always ready, at their final size. Opening only moves the outline and fades between them, which
/// macOS does by itself with Core Animation, so it stays smooth whatever the app is doing. Animating the size
/// in SwiftUI meant laying out the whole panel again for every frame.
@MainActor
final class NotchContainer: NSView {
    var onHoverChange: () -> Void = {}

    private let closedPage: NSView
    private let openPage: NSView
    private let outline = CAShapeLayer()

    private var closedSize = CGSize.zero
    private var showsNumbers = true
    private(set) var isOpen = false

    private static let openTime = 0.30
    private static let closeTime = 0.26

    init(closed: some View, open: some View) {
        closedPage = Self.page(closed)
        openPage = Self.page(open)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.mask = outline
        openPage.isHidden = true
        addSubview(closedPage)
        addSubview(openPage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// A plain view around the SwiftUI one, so its layer can be moved without SwiftUI noticing.
    private static func page(_ content: some View) -> NSView {
        let page = NSView()
        page.wantsLayer = true
        let hosting = PageHostingView(rootView: content.environment(\.colorScheme, .dark))
        hosting.autoresizingMask = [.width, .height]
        page.addSubview(hosting)
        return page
    }

    // MARK: Layout

    func setClosed(size: CGSize, showsNumbers: Bool) {
        closedSize = size
        self.showsNumbers = showsNumbers
        if !isOpen { closedPage.isHidden = !showsNumbers }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        place(closedPage, size: closedSize)
        place(openPage, size: NotchState.openSize)
        withoutImplicitAnimations {
            outline.frame = bounds
            outline.path = path(open: isOpen)
        }
    }

    /// Against the top edge, in the middle.
    private func place(_ page: NSView, size: CGSize) {
        let frame = NSRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height,
                           width: size.width, height: size.height)
        if page.frame != frame { page.frame = frame }
    }

    /// Draws the open panel once without showing it, so the first time it opens is as quick as the next.
    func prepare() {
        openPage.alphaValue = 0
        openPage.isHidden = false
        layoutSubtreeIfNeeded()
        displayIfNeeded()
        CATransaction.flush()
        openPage.isHidden = true
        openPage.alphaValue = 1
    }

    // MARK: Opening and closing

    /// The window must already be large enough for the open panel.
    func animate(open: Bool) {
        isOpen = open
        layoutSubtreeIfNeeded()
        let duration = open ? Self.openTime : Self.closeTime
        // Starts from what is on screen, in case the previous movement hasn't finished.
        let isMoving = outline.animation(forKey: "move") != nil
        let from = isMoving ? outline.presentation()?.path : nil
        let to = path(open: open)
        withoutImplicitAnimations {
            outline.add(CASpringAnimation.smooth("path", from: from ?? path(open: !open), to: to, duration: duration), forKey: "move")
            outline.path = to
            fade(openPage, isVisible: open, scale: 0.94, duration: duration)
            if showsNumbers || !closedPage.isHidden {
                fade(closedPage, isVisible: !open && showsNumbers, scale: 1, duration: duration * 0.7)
            }
        }
    }

    /// Call when the closing or opening movement is over.
    func finish() {
        outline.removeAnimation(forKey: "move")
        openPage.isHidden = !isOpen
        closedPage.isHidden = isOpen || !showsNumbers
        for page in [openPage, closedPage] { page.layer?.removeAllAnimations() }
    }

    private func fade(_ page: NSView, isVisible: Bool, scale: CGFloat, duration: Double) {
        guard let layer = page.layer else { return }
        // Scaled around the middle of the top edge. AppKit places layers by their bottom left corner.
        let small = CATransform3DConcat(CATransform3DMakeScale(scale, scale, 1),
                                        CATransform3DMakeTranslation(page.bounds.width / 2 * (1 - scale),
                                                                     page.bounds.height * (1 - scale), 0))
        let current = page.isHidden ? nil : layer.presentation()
        let opacity = page.isHidden ? 0 : (current?.opacity ?? 1)
        let transform = page.isHidden ? small : (current?.transform ?? CATransform3DIdentity)
        page.isHidden = false

        let changes = [
            CASpringAnimation.smooth("opacity", from: opacity, to: isVisible ? 1 : 0, duration: duration),
            CASpringAnimation.smooth("transform", from: transform, to: isVisible ? CATransform3DIdentity : small, duration: duration),
        ]
        for change in changes {
            // Stays faded out until `finish` hides the page.
            change.fillMode = .forwards
            change.isRemovedOnCompletion = isVisible
            layer.add(change, forKey: change.keyPath)
        }
    }

    private func withoutImplicitAnimations(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    // MARK: Shape

    private func path(open: Bool) -> CGPath {
        Self.outline(size: open ? NotchState.openSize : closedSize,
                     topRadius: open ? 12 : 6, bottomRadius: open ? 26 : 10, in: bounds)
    }

    /// Hangs from the top edge, flaring outward where it meets the edge. Always built from the same
    /// pieces, so one outline can turn into another.
    static func outline(size: CGSize, topRadius: CGFloat, bottomRadius: CGFloat, in bounds: CGRect) -> CGPath {
        let rect = CGRect(x: bounds.midX - size.width / 2, y: bounds.maxY - size.height, width: size.width, height: size.height)
        let left = rect.minX + topRadius
        let right = rect.maxX - topRadius
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - topRadius), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: left, y: rect.minY + bottomRadius))
        path.addQuadCurve(to: CGPoint(x: left + bottomRadius, y: rect.minY), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: right - bottomRadius, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.minY + bottomRadius), control: CGPoint(x: right, y: rect.minY))
        path.addLine(to: CGPoint(x: right, y: rect.maxY - topRadius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: right, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        outline.contentsScale = window?.backingScaleFactor ?? 2
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHoverChange() }
    override func mouseExited(with event: NSEvent) { onHoverChange() }
}
