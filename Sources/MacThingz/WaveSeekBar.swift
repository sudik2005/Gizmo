import AppKit
import SwiftUI

/// Thin seek line. The played part ripples gently while music plays and goes flat when paused;
/// the rest is a plain line. The movement is only decoration: it doesn't follow the actual sound.
struct WaveSeekBar: View {
    /// From 0 to 1.
    let progress: Double
    let isPlaying: Bool
    let valueText: (Double) -> String
    let onDrag: (Double?) -> Void
    let onChange: (Double) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DragControl(value: progress, label: "Position in song", valueText: valueText, inset: WaveLineView.knob / 2,
                    onDrag: onDrag, onChange: onChange) { progress in
            WaveLine(progress: progress, isMoving: isPlaying && !reduceMotion)
                .allowsHitTesting(false)
        }
    }
}

private struct WaveLine: NSViewRepresentable {
    let progress: Double
    let isMoving: Bool

    func makeNSView(context: Context) -> WaveLineView { WaveLineView() }

    func updateNSView(_ view: WaveLineView, context: Context) {
        view.progress = progress
        view.isMoving = isMoving
    }
}

/// Drawn with Core Animation layers: macOS slides a ready-made wave along, so the app itself has
/// nothing to redraw. Redrawing it in SwiftUI 30 times a second took about 15% of a CPU core.
private final class WaveLineView: NSView {
    static let knob: CGFloat = 8
    private static let lineWidth: CGFloat = 2
    private static let waveHeight: CGFloat = 2.2
    private static let waveLength: CGFloat = 18
    /// Seconds for the wave to move by one wave length.
    private static let period = 1.3

    var progress = 0.0 {
        didSet { if progress != oldValue { needsLayout = true } }
    }
    var isMoving = false {
        didSet { if isMoving != oldValue { updateMovement() } }
    }

    private let rest = CALayer()
    /// Cuts the wave off at the current position.
    private let played = CALayer()
    private let wave = CAShapeLayer()
    private let knobLayer = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let color = NSColor(Palette.primary).cgColor
        rest.backgroundColor = NSColor(Palette.primary).withAlphaComponent(0.22).cgColor
        rest.cornerRadius = Self.lineWidth / 2
        knobLayer.backgroundColor = color
        knobLayer.cornerRadius = Self.knob / 2
        wave.strokeColor = color
        wave.fillColor = nil
        wave.lineWidth = Self.lineWidth
        played.masksToBounds = true
        played.addSublayer(wave)
        for part in [rest, played, knobLayer] { layer?.addSublayer(part) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let middle = bounds.midY
        let start = Self.knob / 2
        let end = max(bounds.width - Self.knob / 2, start)
        let current = start + (end - start) * progress

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rest.frame = CGRect(x: current, y: middle - Self.lineWidth / 2, width: end - current, height: Self.lineWidth)
        played.frame = CGRect(x: start, y: 0, width: current - start, height: bounds.height)
        knobLayer.frame = CGRect(x: current - Self.knob / 2, y: middle - Self.knob / 2, width: Self.knob, height: Self.knob)
        if wave.bounds.size != bounds.size {
            wave.frame = bounds
            wave.path = path(height: isMoving ? Self.waveHeight : 0)
        }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        wave.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Animations are dropped when a view leaves its window.
        if window != nil && isMoving { startSliding() }
    }

    // The panel is kept while it is closed; the wave shouldn't cost anything then.
    override func viewDidHide() {
        super.viewDidHide()
        wave.removeAnimation(forKey: "slide")
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if isMoving { startSliding() }
    }

    /// A wave that starts one wave length early, so it can slide right without leaving a gap.
    private func path(height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for x in stride(from: -Self.waveLength, through: bounds.width, by: 1) {
            let point = CGPoint(x: x, y: bounds.midY + sin(x / Self.waveLength * 2 * .pi) * height)
            if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private func updateMovement() {
        let target = path(height: isMoving ? Self.waveHeight : 0)
        let settle = CABasicAnimation(keyPath: "path")
        settle.fromValue = wave.presentation()?.path ?? wave.path
        settle.toValue = target
        settle.duration = 0.5
        settle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        wave.add(settle, forKey: "settle")
        wave.path = target

        if isMoving {
            startSliding()
        } else {
            // Keep sliding until the line is flat, when stopping can't be seen.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                if let self, !self.isMoving { self.wave.removeAnimation(forKey: "slide") }
            }
        }
    }

    private func startSliding() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, wave.animation(forKey: "slide") == nil else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = 0
        slide.toValue = Self.waveLength
        slide.duration = Self.period
        slide.repeatCount = .infinity
        slide.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        wave.add(slide, forKey: "slide")
    }
}
