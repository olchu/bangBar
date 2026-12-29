import SwiftUI

/// What the panel's content lies on, in every state: the material, its edges, the compact strip's content, and the
/// artwork that flies between the strip and the now-playing widget.
struct PanelBackdropView: View {
    @ObservedObject var state: PanelState
    // Not observed: nothing here reads their values, and their ticks would re-render the backdrop.
    let nowPlaying: NowPlayingService
    let pomodoro: PomodoroService
    let clipboardHistory: ClipboardHistoryService

    @Environment(\.panelTheme) private var theme

    var body: some View {
        // The compact strip lies within the black notch strip, so it skips the material (and Liquid Glass's
        // backdrop) altogether; a collapsing panel keeps its material while it shrinks.
        let material = state.isCompact ? PanelMaterial.black : theme.material

        ZStack {
            PanelBackground(material: material, stripHeight: state.topSafeInset)
                .ignoresSafeArea()

            if state.isCompact {
                compactWidget
                    .focusReveal(
                        isShown: !state.compactContentCovered,
                        hiddenScale: 0.85,
                        exitDuration: PanelLayout.compactContentExitDuration
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if !material.hasNotchStrip {
                GlassRim()
            }

            if theme.glowingOutline, state.isExpanded {
                GlowingOutline(accent: theme.accent, fadeStart: material.hasNotchStrip ? state.topSafeInset : 0)
                    .transition(.opacity.animation(.panelContentFade))
            }

            if state.isArtworkHeroShown {
                ArtworkHeroView(service: nowPlaying, flight: state.artworkHero)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(NotchPanelShape())
        .animation(PanelLayout.compactSwitchAnimation, value: state.isCompact)
        // Scoped to the scale: on the whole tree, every frame laid everything out again. Opening, `HoverPanel` plays it.
        .animation(state.isCompact ? .easeInOut(duration: PanelLayout.collapseDuration) : nil) {
            $0.scaleEffect(state.isCompact ? 1 : PanelLayout.expandedPanelScale, anchor: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var compactWidget: some View {
        switch state.compactContent {
        case .clipboardGroup:
            CompactClipboardGroupWidget(service: clipboardHistory)
        case .pomodoro:
            CompactPomodoroWidget(service: pomodoro)
        case .nowPlaying:
            CompactNowPlayingWidget(
                service: nowPlaying,
                artworkRevealAllowed: state.compactArtworkRevealAllowed,
                indicatorRevealAllowed: state.compactIndicatorRevealAllowed,
                animateArtworkReveal: state.compactArtworkRevealAnimated,
                hideArtwork: state.isArtworkHeroShown
            )
        }
    }
}

/// The notch's outline on glass. In a view of its own, outside the panel's opening and closing scale.
struct PanelNotchFrame: View {
    @ObservedObject var state: PanelState
    @Environment(\.panelTheme) private var theme

    var body: some View {
        ZStack(alignment: .top) {
            if !theme.material.hasNotchStrip, state.notchSize != .zero {
                NotchFrame(notchSize: state.notchSize)
                    .fade(isShown: state.isExpanded && state.contentVisible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension View {
    /// Runs apart from the animations of whatever else changes with `isShown`.
    func fade(isShown: Bool, animation fade: Animation = .panelContentFade) -> some View {
        animation(fade) { $0.opacity(isShown ? 1 : 0) }
    }
}

extension Animation {
    static let panelContentFade = Animation.easeOut(duration: PanelLayout.contentFadeDuration)
}
