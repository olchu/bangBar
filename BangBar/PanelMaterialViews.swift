import SwiftUI

extension PanelMaterial {
    static let graphiteColor = Color(.sRGB, red: 0x16 / 255, green: 0x16 / 255, blue: 0x18 / 255)
}

/// The panel's material under its content, with the strip at the notch always black, or the notch would read as a
/// hole in the panel. The strip blends into the material just below it.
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

    /// Over glass the dark band shows most, so there it starts right under the notch and fades sooner; the solid
    /// black still covers the notch itself, or its edge would show.
    private var solidHeight: CGFloat {
        material == .liquidGlass ? max(stripHeight - PanelLayout.notchContentClearance, 0) : stripHeight
    }

    private var blendHeight: CGFloat {
        material == .liquidGlass ? 24 : Self.stripBlend
    }

    var body: some View {
        // An overlay, so the strip never sizes the background: the compact strip is shorter than strip plus blend.
        materialFill.overlay(alignment: .top) {
            VStack(spacing: 0) {
                Color.black.frame(height: solidHeight)
                Self.stripFade.frame(height: blendHeight)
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
            // Plain glass is too light for widgets made for a dark surface, and a black glass tint lightens it.
            Color.clear
                .glassEffect(.regular, in: Rectangle())
                .overlay(Color.black.opacity(0.45))
        }
    }
}

/// The panel's sides and bottom in the accent with a soft glow, fading in under the notch strip so no line runs
/// along the top of the screen. Drawn inside the panel's clip, so only the inner half of each stroke shows.
/// Stacked strokes rather than a blur and a mask: it redraws on every frame of the panel's spring.
struct GlowingOutline: View {
    let accent: Color
    let stripHeight: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            let shape = NotchPanelShape(closesTop: false)
            ZStack {
                ForEach([(12.0, 0.12), (7.0, 0.25), (2.0, 0.95)], id: \.0) { width, opacity in
                    shape.stroke(
                        LinearGradient(
                            stops: [
                                .init(color: accent.opacity(0), location: stripHeight / height),
                                .init(color: accent.opacity(opacity), location: (stripHeight + PanelBackground.stripBlend) / height),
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
