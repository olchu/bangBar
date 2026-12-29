import AppKit

/// Holds the panel's SwiftUI views and plays its opening and closing. Core Animation runs these: animated from
/// SwiftUI, every display frame was laid out, diffed and committed by the app.
final class PanelScalingView: NSView {
    private static let scaleKey = "panelScale"
    private static let opacityKey = "panelOpacity"

    override var isFlipped: Bool { true }

    /// The widgets and other surfaces, over the rest.
    var content: NSView? {
        didSet {
            content.map(addSubview)
            layoutContent()
        }
    }

    /// Behind the compact strip the content keeps the open size, so the resizing window does not lay it out on every
    /// frame. It goes at once: fading, it would show beyond the edges of the shrinking panel.
    var hidesContent = false {
        didSet {
            guard hidesContent != oldValue else { return }
            content?.isHidden = hidesContent
            layoutContent()
        }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutContent()
    }

    private func layoutContent() {
        guard let content, !hidesContent, content.frame != bounds else { return }
        content.frame = bounds
    }

    /// Shows the panel as it is, ending any animation.
    func showAtRest() {
        removeAnimations()
        alphaValue = 1
    }

    func hideAtOnce() {
        removeAnimations()
        alphaValue = 0
    }

    /// Springs open from `scale`, or from wherever an unfinished collapse has got to.
    func expand(from scale: CGFloat, fadesIn: Bool = true) {
        let current = currentAppearance
        removeAnimations()
        alphaValue = 1
        let startScale = current?.scale ?? scale
        let startOpacity = current?.opacity ?? (fadesIn ? 0 : 1)

        let spring = { (keyPath: String) in
            let animation = CASpringAnimation(perceptualDuration: PanelLayout.expansionResponse, bounce: 1 - PanelLayout.expansionDamping)
            animation.keyPath = keyPath
            animation.duration = animation.settlingDuration
            return animation
        }
        let scaling = spring("transform")
        scaling.fromValue = transform(scale: startScale)
        scaling.toValue = CATransform3DIdentity
        layer?.add(scaling, forKey: Self.scaleKey)
        guard startOpacity < 1 else { return }
        let fade = spring("opacity")
        fade.fromValue = startOpacity
        fade.toValue = 1
        layer?.add(fade, forKey: Self.opacityKey)
    }

    /// Shrinks to `scale` and stays hidden. The black stays opaque until it has shrunk; fading with it read as a grey ghost.
    func collapse(to scale: CGFloat) {
        let current = currentAppearance
        removeAnimations()
        alphaValue = 0

        let scaling = CABasicAnimation(keyPath: "transform")
        scaling.fromValue = transform(scale: current?.scale ?? 1)
        scaling.toValue = transform(scale: scale)
        scaling.duration = PanelLayout.collapseDuration
        scaling.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        scaling.fillMode = .forwards
        scaling.isRemovedOnCompletion = false
        layer?.add(scaling, forKey: Self.scaleKey)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current?.opacity ?? 1
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + PanelLayout.collapseFadeDelay
        fade.duration = PanelLayout.collapseFadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .backwards
        layer?.add(fade, forKey: Self.opacityKey)
    }

    private func removeAnimations() {
        layer?.removeAnimation(forKey: Self.scaleKey)
        layer?.removeAnimation(forKey: Self.opacityKey)
    }

    /// What is on screen mid-animation; nil at rest.
    private var currentAppearance: (scale: CGFloat, opacity: Float)? {
        guard let layer, layer.animation(forKey: Self.scaleKey) != nil, let shown = layer.presentation() else { return nil }
        return (shown.transform.m11, shown.opacity)
    }

    /// Scales about the middle of the top edge, whatever anchor AppKit gave the layer.
    private func transform(scale: CGFloat) -> CATransform3D {
        guard let layer else { return CATransform3DIdentity }
        let x = bounds.width * (0.5 - layer.anchorPoint.x)
        let y = bounds.height * ((layer.contentsAreFlipped() ? 0 : 1) - layer.anchorPoint.y)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
    }
}

/// Keeps a view of a constant size at the middle of the top edge, out of the mouse's way.
final class NotchFrameContainer: NSView {
    private let content: NSView

    init(content: NSView, size: NSSize) {
        self.content = content
        super.init(frame: .zero)
        content.setFrameSize(size)
        content.autoresizingMask = []
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        content.setFrameOrigin(NSPoint(x: (bounds.width - content.frame.width) / 2, y: 0))
    }
}
