import AppKit
import Combine
import SwiftUI

/// The bars are Core Animation layers, so the render server interpolates every frame: a SwiftUI animation
/// that never settles (repeatForever, or live levels every ~85 ms) re-lays out the window on the main thread
/// at the display refresh rate.
struct PlayingIndicator: NSViewRepresentable {
    /// nil pulses the bars instead of showing live levels.
    let levels: LiveAudioLevels?
    let isPlaying: Bool

    func makeNSView(context: Context) -> PlayingIndicatorView {
        PlayingIndicatorView()
    }

    func updateNSView(_ view: PlayingIndicatorView, context: Context) {
        view.update(isPlaying: isPlaying, levels: levels)
    }
}

extension CAFrameRateRange {
    /// Small ambient animations look the same at 30 Hz, and the render server composites a quarter of the frames
    /// it would at 120 Hz.
    static let ambientAnimation = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
}

final class PlayingIndicatorView: NSView {
    private static let idleHeights: [CGFloat] = [0.46, 0.68, 0.86, 0.58]
    private static let activeHeights: [CGFloat] = [0.88, 0.42, 0.72, 0.96]
    private static let barWidth: CGFloat = 2.5
    private static let barSpacing: CGFloat = 3
    private static let scaleKeyPath = "transform.scale.y"
    private static let pulseKey = "pulse"
    private static let settleDuration: CFTimeInterval = 0.18
    private static let linear = CAMediaTimingFunction(name: .linear)
    private static let easeOut = CAMediaTimingFunction(name: .easeOut)
    private static let easeInEaseOut = CAMediaTimingFunction(name: .easeInEaseOut)

    private let bars: [CALayer]
    private var isPlaying = false
    private var levels: LiveAudioLevels?
    private var levelsSubscription: AnyCancellable?

    init() {
        bars = Self.idleHeights.map { _ in
            let bar = CALayer()
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.cornerRadius = Self.barWidth / 2
            bar.actions = ["transform": NSNull(), "bounds": NSNull(), "position": NSNull()]
            return bar
        }
        super.init(frame: .zero)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let totalWidth = CGFloat(bars.count) * Self.barWidth + CGFloat(bars.count - 1) * Self.barSpacing
        let originX = (bounds.width - totalWidth) / 2
        for (index, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: bounds.height)
            bar.position = CGPoint(
                x: originX + CGFloat(index) * (Self.barWidth + Self.barSpacing) + Self.barWidth / 2,
                y: 0
            )
        }
    }

    /// The pulse runs only while on screen; a window that comes back restarts it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyState(animated: false)
    }

    func update(isPlaying: Bool, levels: LiveAudioLevels?) {
        guard isPlaying != self.isPlaying || levels !== self.levels else { return }
        self.isPlaying = isPlaying
        self.levels = levels
        applyState(animated: true)
    }

    private func applyState(animated: Bool) {
        levelsSubscription = nil
        let opacity: CGFloat = isPlaying ? (levels == nil ? 0.36 : 0.58) : 0.16
        let color = NSColor.white.withAlphaComponent(opacity).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.18)
        bars.forEach { $0.backgroundColor = color }
        CATransaction.commit()

        guard isPlaying, window != nil else {
            for (bar, height) in zip(bars, Self.idleHeights) {
                setScale(height, of: bar, duration: animated ? 0.18 : 0, timing: Self.easeOut)
            }
            return
        }
        if let levels {
            levelsSubscription = levels.$values.sink { [weak self] values in
                self?.showLevels(values)
            }
        } else {
            startPulse(animated: animated)
        }
    }

    private func showLevels(_ values: [Double]) {
        for (bar, level) in zip(bars, values) {
            setScale(0.08 + CGFloat(level) * 0.92, of: bar, duration: 0.1, timing: Self.linear)
        }
    }

    /// Bars coming from live levels settle to the idle height first, so switching modes does not snap them.
    private func startPulse(animated: Bool) {
        let now = CACurrentMediaTime()
        let settle = animated ? Self.settleDuration : 0
        for (index, bar) in bars.enumerated() {
            setScale(Self.idleHeights[index], of: bar, duration: settle, timing: Self.easeOut)
            let pulse = CABasicAnimation(keyPath: Self.scaleKeyPath)
            pulse.fromValue = Self.idleHeights[index]
            pulse.toValue = Self.activeHeights[index]
            pulse.duration = 0.46 + Double(index) * 0.08
            pulse.beginTime = now + settle + Double(index) * 0.07
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = Self.easeInEaseOut
            pulse.preferredFrameRateRange = .ambientAnimation
            bar.add(pulse, forKey: Self.pulseKey)
        }
    }

    /// Starts from what is on screen, so a new level or a stop picks up mid-animation without a jump.
    /// A zero duration jumps straight to `scale`.
    private func setScale(
        _ scale: CGFloat,
        of bar: CALayer,
        duration: CFTimeInterval = 0,
        timing: CAMediaTimingFunction = PlayingIndicatorView.linear
    ) {
        let current = bar.presentation()?.value(forKeyPath: Self.scaleKeyPath) as? CGFloat
        bar.transform = CATransform3DMakeScale(1, scale, 1)
        bar.removeAnimation(forKey: Self.pulseKey)

        guard duration > 0, let current, current != scale else {
            bar.removeAnimation(forKey: Self.scaleKeyPath)
            return
        }
        let animation = CABasicAnimation(keyPath: Self.scaleKeyPath)
        animation.fromValue = current
        animation.toValue = scale
        animation.duration = duration
        animation.timingFunction = timing
        animation.preferredFrameRateRange = .ambientAnimation
        bar.add(animation, forKey: Self.scaleKeyPath)
    }
}
