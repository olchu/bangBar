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
