import AppKit
import SwiftUI

/// Two pages side by side, of which one is visible. Core Animation slides them, so the app has
/// nothing to redraw during the movement.
struct Pager<First: View, Second: View>: NSViewRepresentable {
    let showsSecond: Bool
    let cornerRadius: CGFloat
    @ViewBuilder let first: First
    @ViewBuilder let second: Second

    func makeNSView(context: Context) -> PagerView {
        PagerView(first: PageHostingView(rootView: first.environment(\.colorScheme, .dark)),
                  second: PageHostingView(rootView: second.environment(\.colorScheme, .dark)),
                  showsSecond: showsSecond, cornerRadius: cornerRadius)
    }

    // The pages follow their own data, so only the visible one needs to be updated here.
    func updateNSView(_ view: PagerView, context: Context) { view.showsSecond = showsSecond }
}

final class PagerView: NSView {
    var showsSecond: Bool {
        didSet { if showsSecond != oldValue { slide() } }
    }

    private let first: NSView
    private let second: NSView
    /// Counts the slides, so the end of an interrupted one is ignored.
    private var slides = 0

    init(first: NSView, second: NSView, showsSecond: Bool, cornerRadius: CGFloat) {
        self.first = first
        self.second = second
        self.showsSecond = showsSecond
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        for page in [first, second] {
            page.autoresizingMask = [.width, .height]
            page.frame = bounds
            addSubview(page)
        }
        hideOtherPage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func hideOtherPage() {
        first.isHidden = showsSecond
        second.isHidden = !showsSecond
    }

    private func slide() {
        slides += 1
        let slide = slides
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.slides == slide else { return }
                self.hideOtherPage()
                for page in [self.first, self.second] { page.layer?.removeAllAnimations() }
            }
        }
        move(first, to: showsSecond ? -bounds.width : 0, hiddenAt: -bounds.width)
        move(second, to: showsSecond ? 0 : bounds.width, hiddenAt: bounds.width)
        CATransaction.commit()
    }

    private func move(_ page: NSView, to x: CGFloat, hiddenAt hiddenX: CGFloat) {
        guard let layer = page.layer else { return }
        let from = page.isHidden ? hiddenX : layer.presentation()?.affineTransform().tx ?? 0
        page.isHidden = false
        let animation = CASpringAnimation.smooth("transform.translation.x", from: from, to: x, duration: 0.28)
        // Stays off to the side until it is hidden.
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: "slide")
    }
}
