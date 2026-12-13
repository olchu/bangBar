import SwiftUI

/// Card height shared by Clipboard History and the file shelf.
let clipboardCardHeight = PanelLayout.nowPlayingWidgetHeight - 4

struct ClipboardCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// A small square action button laid over a card's corner on hover.
struct CardOverlayButton: View {
    let systemImage: String
    let tint: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Color.black.opacity(0.78))
                .clipShape(.rect(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(Color.white.opacity(0.12))
                }
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

extension View {
    /// The panel card look: a faint fill and an outline that turns accent-colored while highlighted.
    func panelCardChrome(isHighlighted: Bool, accentColor: Color) -> some View {
        background(Color.white.opacity(0.035))
            .clipShape(.rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        isHighlighted ? accentColor.opacity(0.9) : Color.white.opacity(0.13),
                        lineWidth: isHighlighted ? 1.5 : 1
                    )
            }
    }
}

struct ProgressLine: View {
    let progress: Double
    let accentColor: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(accentColor)
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 3)
        .animation(.easeOut(duration: 0.2), value: progress)
    }
}

/// The file shelf's card frame: fixed size, card chrome, and a corner button that appears on hover.
struct ShelfCardFrame<Content: View>: View {
    let accentColor: Color
    let buttonHelp: String
    let buttonAction: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovering = false

    var body: some View {
        content
            .padding(8)
            .frame(width: 112, height: clipboardCardHeight)
            .panelCardChrome(isHighlighted: isHovering, accentColor: accentColor)
            .overlay(alignment: .topTrailing) {
                if isHovering {
                    CardOverlayButton(systemImage: "xmark", tint: accentColor.opacity(0.95), help: buttonHelp, action: buttonAction)
                        .padding(5)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .contentShape(.rect)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }
    }
}

extension View {
    /// Fades the bottom rows out by masking them rather than painting black over them, so it works on any material.
    func bottomScrollFade(height: CGFloat) -> some View {
        mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}
