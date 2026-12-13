import SwiftUI

extension PanelMaterial {
    static let graphiteColor = Color(.sRGB, red: 0x16 / 255, green: 0x16 / 255, blue: 0x18 / 255)
}

/// The panel's material under its content. On black and graphite the strip at the notch stays black, or the notch
/// would read as a hole in the panel, and blends into the material just below it.
struct PanelBackground: View {
    static let stripBlend: CGFloat = 40

    /// A scrim curve, not a straight line: a linear fade reads as a hard band at both ends (Mach bands).
    static let stripFade = LinearGradient(
        stops: [
            (0, 1), (0.081, 0.987), (0.155, 0.951), (0.225, 0.896), (0.29, 0.825), (0.353, 0.741), (0.412, 0.648),
            (0.471, 0.55), (0.529, 0.45), (0.588, 0.352), (0.647, 0.259), (0.71, 0.175), (0.775, 0.104),
            (0.845, 0.049), (0.919, 0.013), (1, 0),
        ].map { location, opacity in Gradient.Stop(color: .black.opacity(opacity), location: location) },
        startPoint: .top,
        endPoint: .bottom
    )

    let material: PanelMaterial
    let stripHeight: CGFloat

    var body: some View {
        // An overlay, so the strip never sizes the background: the compact strip is shorter than strip plus blend.
        materialFill.overlay(alignment: .top) {
            if material.hasNotchStrip {
                VStack(spacing: 0) {
                    Color.black.frame(height: stripHeight)
                    Self.stripFade.frame(height: Self.stripBlend)
                }
            }
        }
    }

    @ViewBuilder
    private var materialFill: some View {
        switch material {
        case .black:
            Color.black
        case .graphite:
            PanelMaterial.graphiteColor
        case .liquidGlass:
            // Plain glass is too light for widgets made for a dark surface, and a black glass tint lightens it, so
            // the glass sits over black at 0.45. Drawn in the panel's own shape, the glass keeps the system's
            // edge highlights, like the Dock's; a rectangle clipped to the shape lost them.
            let shape = NotchPanelShape()
            ZStack {
                shape.fill(Color.black.opacity(0.45))
                Color.clear.glassEffect(.regular, in: shape)
            }
        }
    }
}

/// The panel's sides and bottom in the accent with a soft glow, fading in from `fadeStart` (under the notch strip,
/// or the top on glass) so no line runs along the top of the screen. Drawn inside the panel's clip, so only the
/// inner half of each stroke shows. Stacked strokes rather than a blur and a mask: it redraws on every frame of the
/// panel's spring.
struct GlowingOutline: View {
    static let fadeIn: CGFloat = 14

    let accent: Color
    let fadeStart: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            let shape = NotchPanelShape(closesTop: false)
            ZStack {
                ForEach([(12.0, 0.12), (7.0, 0.25), (2.0, 0.95)], id: \.0) { width, opacity in
                    shape.stroke(
                        LinearGradient(
                            stops: [
                                .init(color: accent.opacity(0), location: fadeStart / height),
                                .init(color: accent.opacity(opacity), location: (fadeStart + Self.fadeIn) / height),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: width
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A hairline along the panel's sides and bottom on top of the glass's own edge, brighter at the top, so the rim
/// reads as clearly as the Dock's. 2 pt wide: the panel's clip keeps only the inner point.
struct GlassRim: View {
    var body: some View {
        NotchPanelShape(closesTop: false)
            .stroke(
                LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom),
                lineWidth: 2
            )
            .allowsHitTesting(false)
    }
}

/// A thin light line around the notch on glass, so the black camera housing reads as framed rather than as a hole.
/// Drawn outside the panel's scale effect: it must keep the notch's real size while the panel springs open.
/// It follows the housing's outline: the concave flares where it meets the bezel at the top, straight sides and
/// rounded bottom corners. macOS does not report the radii; these match the 14 and 16 inch MacBook Pro by eye.
struct NotchFrame: View {
    static let gap: CGFloat = 1
    static let topFlareRadius: CGFloat = 6
    static let bottomCornerRadius: CGFloat = 10

    let notchSize: CGSize

    var body: some View {
        NotchPanelShape(
            topRadius: Self.topFlareRadius,
            bottomRadius: Self.bottomCornerRadius + Self.gap,
            topEarInset: 0,
            closesTop: false
        )
        .stroke(Color.white.opacity(0.32), lineWidth: 1)
        .frame(
            width: notchSize.width + (Self.gap + Self.topFlareRadius) * 2,
            height: notchSize.height + Self.gap
        )
        .allowsHitTesting(false)
    }
}
