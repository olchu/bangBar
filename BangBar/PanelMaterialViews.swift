import SwiftUI

extension PanelMaterial {
    static let graphiteColor = Color(.sRGB, red: 0x16 / 255, green: 0x16 / 255, blue: 0x18 / 255)
}

/// The panel's material under its content, with the strip at the notch always black, or the notch would read as a
/// hole in the panel. The strip blends into the material just below it.
struct PanelBackground: View {
    static let stripBlend: CGFloat = 14

    let material: PanelMaterial
    let stripHeight: CGFloat

    var body: some View {
        // An overlay, so the strip never sizes the background: the compact strip is shorter than strip plus blend.
        materialFill.overlay(alignment: .top) {
            VStack(spacing: 0) {
                Color.black.frame(height: stripHeight)
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.stripBlend)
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
