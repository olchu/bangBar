import AppKit
import Combine
import SwiftUI

struct PanelTheme: Equatable {
    var accent: Color

    static let standard = PanelTheme(accent: Color(hex: BangBarSettings.defaultAccentColorHex))
}

extension EnvironmentValues {
    @Entry var panelTheme = PanelTheme.standard
}

struct ThemeReader<Content: View>: View {
    @ObservedObject var themeService: PanelThemeService
    @ViewBuilder let content: Content

    var body: some View {
        content.environment(\.panelTheme, themeService.theme)
    }
}

/// Publishes the theme: the fixed accent, or the artwork's color while "Accent from artwork" is on.
@MainActor
final class PanelThemeService: ObservableObject {
    @Published private(set) var theme: PanelTheme

    private var cancellables: Set<AnyCancellable> = []
    private var accentTask: Task<Void, Never>?
    private var fixedAccentHex: String?
    /// The last artwork's color, so a settings change does not sample the same artwork again.
    private var artworkAccent: (artwork: NSImage, accent: Color?)?

    init(nowPlaying: NowPlayingService) {
        let defaults = UserDefaults.standard
        theme = PanelTheme(accent: Color(hex: defaults.accentColorHex ?? ""))
        // Through KVO on just these keys: UserDefaults.didChangeNotification fires for every write in the app.
        Publishers.CombineLatest3(
            nowPlaying.$info.map(\.artwork).removeDuplicates { $0 === $1 },
            defaults.publisher(for: \.accentFollowsArtwork),
            defaults.publisher(for: \.accentColorHex)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] artwork, followsArtwork, hex in
            self?.update(artwork: followsArtwork ? artwork : nil, fixedAccentHex: hex ?? "")
        }
        .store(in: &cancellables)
    }

    /// Track changes cross-fade; a color picked in Settings applies at once, since the picker writes on every drag.
    private func update(artwork: NSImage?, fixedAccentHex: String) {
        accentTask?.cancel()
        let animated = fixedAccentHex == self.fixedAccentHex
        self.fixedAccentHex = fixedAccentHex
        let fixedAccent = Color(hex: fixedAccentHex)
        guard let artwork, let image = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            setAccent(fixedAccent, animated: animated)
            return
        }
        if let cached = artworkAccent, cached.artwork === artwork {
            setAccent(cached.accent ?? fixedAccent, animated: animated)
            return
        }
        accentTask = Task {
            let color = await Task.detached(priority: .utility) {
                ArtworkPalette.accent(from: image).map(Color.init(nsColor:))
            }.value
            guard !Task.isCancelled else { return }
            artworkAccent = (artwork, color)
            setAccent(color ?? fixedAccent, animated: color != nil || animated)
        }
    }

    private func setAccent(_ accent: Color, animated: Bool) {
        guard theme.accent != accent else { return }
        var next = theme
        next.accent = accent
        if animated {
            withAnimation(.easeInOut(duration: 0.45)) { theme = next }
        } else {
            theme = next
        }
    }
}
