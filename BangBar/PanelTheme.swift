import AppKit
import Combine
import SwiftUI

enum PanelMaterial: String, CaseIterable, Identifiable {
    case black
    case liquidGlass
    case graphite

    var id: Self { self }

    /// Black and graphite hide the notch in a black strip; glass frames it instead (`NotchFrame`, `GlassRim`).
    var hasNotchStrip: Bool {
        self != .liquidGlass
    }

    var title: String {
        switch self {
        case .black: "Black"
        case .liquidGlass: "Liquid Glass"
        case .graphite: "Graphite"
        }
    }
}

struct PanelTheme: Equatable {
    var accent: Color
    var material = PanelMaterial.black
    var glowingOutline = false

    static let standard = PanelTheme(accent: Color(hex: BangBarSettings.defaultAccentColorHex))
}

/// A named set of the four theme settings, applied at once from Settings › Appearance.
struct ThemePreset: Identifiable, Equatable {
    let title: String
    let material: PanelMaterial
    let glowingOutline: Bool
    /// Nil keeps the user's own accent: the artwork preset only falls back to it when nothing plays.
    let accentHex: String?
    let accentFollowsArtwork: Bool

    var id: String { title }

    static let all = [
        ThemePreset(title: "Midnight", material: .black, glowingOutline: false,
                    accentHex: BangBarSettings.defaultAccentColorHex, accentFollowsArtwork: false),
        ThemePreset(title: "Ocean", material: .liquidGlass, glowingOutline: false, accentHex: "#2EC4B6", accentFollowsArtwork: false),
        ThemePreset(title: "Neon", material: .black, glowingOutline: true, accentHex: "#B14EFF", accentFollowsArtwork: false),
        ThemePreset(title: "Monochrome", material: .graphite, glowingOutline: false, accentHex: "#D1D1D6", accentFollowsArtwork: false),
        ThemePreset(title: "Artwork", material: .black, glowingOutline: true, accentHex: nil, accentFollowsArtwork: true),
    ]

    func matches(material: PanelMaterial, glowingOutline: Bool, accentHex: String, accentFollowsArtwork: Bool) -> Bool {
        self.material == material && self.glowingOutline == glowingOutline
            && self.accentFollowsArtwork == accentFollowsArtwork
            && (self.accentHex == nil || self.accentHex == accentHex)
    }

    func apply(to defaults: UserDefaults = .standard) {
        defaults.set(material.rawValue, forKey: BangBarSettings.Key.panelMaterial)
        defaults.set(glowingOutline, forKey: BangBarSettings.Key.panelGlowingOutline)
        if let accentHex {
            defaults.set(accentHex, forKey: BangBarSettings.Key.accentColorHex)
        }
        defaults.set(accentFollowsArtwork, forKey: BangBarSettings.Key.accentFollowsArtwork)
    }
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
        theme = PanelTheme(
            accent: Color(hex: defaults.accentColorHex ?? ""),
            material: defaults.panelMaterial.flatMap(PanelMaterial.init(rawValue:)) ?? .black,
            glowingOutline: defaults.panelGlowingOutline
        )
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

        Publishers.CombineLatest(defaults.publisher(for: \.panelMaterial), defaults.publisher(for: \.panelGlowingOutline))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] material, glowingOutline in
                self?.setTheme(animated: true) {
                    $0.material = material.flatMap(PanelMaterial.init(rawValue:)) ?? .black
                    $0.glowingOutline = glowingOutline
                }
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
        setTheme(animated: animated) { $0.accent = accent }
    }

    private func setTheme(animated: Bool, _ change: (inout PanelTheme) -> Void) {
        var next = theme
        change(&next)
        guard next != theme else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.45)) { theme = next }
        } else {
            theme = next
        }
    }
}
