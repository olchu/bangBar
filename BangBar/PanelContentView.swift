import SwiftUI
import Combine

struct PanelContentView: View {
    @ObservedObject var state: PanelState
    // Not observed: the root reads none of their values, and their ticks would re-render the whole panel.
    let nowPlaying: NowPlayingService
    let pomodoro: PomodoroService
    let clipboardHistory: ClipboardHistoryService
    let fileShelf: FileShelfService
    let fileConversion: FileConversionService
    let agentStatus: AgentStatusService
    let terminal: TerminalSessionService
    let onOpenSettings: () -> Void
    let onCloseTerminal: () -> Void

    @AppStorage(BangBarSettings.Key.showNowPlayingWidget) private var showNowPlayingWidget = true
    @AppStorage(BangBarSettings.Key.showClockWidget) private var showClockWidget = true
    @AppStorage(BangBarSettings.Key.showMoonWidget) private var showMoonWidget = true
    @AppStorage(BangBarSettings.Key.showMirrorWidget) private var showMirrorWidget = true
    @AppStorage(BangBarSettings.Key.showSystemWidget) private var showSystemWidget = false
    @AppStorage(BangBarSettings.Key.showGitHubWidget) private var showGitHubWidget = false
    @AppStorage(BangBarSettings.Key.showAIUsageWidget) private var showAIUsageWidget = false
    @AppStorage(BangBarSettings.Key.showHabitsWidget) private var showHabitsWidget = false
    @AppStorage(BangBarSettings.Key.showTranslatorWidget) private var showTranslatorWidget = false
    @AppStorage(BangBarSettings.Key.showDayPlansWidget) private var showDayPlansWidget = false
    @AppStorage(BangBarSettings.Key.showPomodoroWidget) private var showPomodoroWidget = true
    @AppStorage(BangBarSettings.Key.showCountdownWidget) private var showCountdownWidget = false
    @AppStorage(BangBarSettings.Key.showRemindersWidget) private var showRemindersWidget = true
    @AppStorage(BangBarSettings.Key.widgetOrder) private var widgetOrderRaw = BangBarSettings.defaultWidgetOrderRaw
    @AppStorage(BangBarSettings.Key.widgetPages) private var widgetPagesRaw = "{}"
    @Environment(\.panelTheme) private var theme
    @StateObject private var mirror = MirrorCameraService()
    @StateObject private var calendarEvents = CalendarEventService()
    @StateObject private var reminders = ReminderService()
    @StateObject private var githubContributions = GitHubContributionsService()
    @StateObject private var aiUsage = AIUsageService()
    @StateObject private var habits = HabitService.shared
    @StateObject private var countdown = CountdownService.shared
    @StateObject private var dayPlans = DayPlanService.shared
    // @State, not @StateObject: only the widgets that show the time observe it, so its ticks skip the root body.
    @State private var panelClock = PanelClock()

    var body: some View {
        let pages = activeWidgetPages()
        let visibleClockWidgets = visibleClockWidgets(in: pages[state.currentPage])
        GeometryReader { geo in
            let hideExpandedArtwork = if let heroProgress = state.artworkHeroProgress {
                heroProgress < 0.995
            } else {
                false
            }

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
                } else {
                    ZStack {
                        // Not while collapsing either: closing from another surface switches back to the widgets at
                        // once, and they would show through the fading content.
                        let hidesWidgets = showsPanelSurface || !state.isExpanded
                        pagedWidgets(pages, hideExpandedArtwork: hideExpandedArtwork)
                            .frame(width: geo.size.width, alignment: .topLeading)
                            .opacity(hidesWidgets ? 0 : 1)
                            .allowsHitTesting(!hidesWidgets)
                            .accessibilityHidden(hidesWidgets)

                        if state.surface == .fileShelf {
                            FileShelfView(
                                service: fileShelf,
                                conversion: fileConversion,
                                isDropActive: state.isFileDropActive,
                                topSafeInset: state.topSafeInset
                            )
                            .transition(.opacity)
                        } else if state.surface == .clipboard {
                            ClipboardHistoryView(
                                service: clipboardHistory,
                                filter: state.clipboardFilter,
                                topSafeInset: state.topSafeInset,
                                isPresented: true
                            )
                            .transition(.opacity)
                        }
                    }
                    .opacity(state.contentVisible ? 1.0 : 0.0)
                    .animation(.easeOut(duration: PanelLayout.contentFadeDuration), value: state.contentVisible)
                    .animation(.easeOut(duration: 0.16), value: state.surface)
                }

                if !state.isCompact, !showsPanelSurface, !pages[1].isEmpty {
                    // Centered in the bottom edge padding, so a widget filled to its full height never touches it.
                    pageIndicator
                        .position(x: geo.size.width / 2, y: geo.size.height - PanelLayout.expandedVisibleEdgePadding / 2)
                        .transaction { transaction in
                            transaction.animation = nil
                            transaction.disablesAnimations = true
                        }
                        .opacity(state.contentVisible ? 1.0 : 0.0)
                        .allowsHitTesting(false)
                }

                if !material.hasNotchStrip {
                    GlassRim()
                        .zIndex(14)
                }

                if theme.glowingOutline, state.isExpanded {
                    GlowingOutline(accent: theme.accent, fadeStart: material.hasNotchStrip ? state.topSafeInset : 0)
                        .opacity(state.contentVisible ? 1 : 0)
                        .animation(.easeOut(duration: PanelLayout.contentFadeDuration), value: state.contentVisible)
                        .zIndex(15)
                }

                if let progress = state.artworkHeroProgress {
                    ArtworkHeroView(
                        service: nowPlaying,
                        progress: progress,
                        panelSize: geo.size
                    )
                    .allowsHitTesting(false)
                    .zIndex(10)
                }

                if state.isExpanded {
                    PanelTopBar(
                        surface: $state.surface,
                        terminal: terminal,
                        onCloseTerminal: onCloseTerminal,
                        clipboardFilter: $state.clipboardFilter,
                        width: geo.size.width,
                        height: state.topSafeInset,
                        notchWidth: state.notchSize.width,
                        clipboardHistory: clipboardHistory,
                        fileShelf: fileShelf,
                        onOpenSettings: onOpenSettings
                    )
                    .opacity(state.contentVisible ? 1.0 : 0.0)
                    .animation(.easeOut(duration: PanelLayout.contentFadeDuration), value: state.contentVisible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .zIndex(20)
                }
            }
        }
        .clipShape(NotchPanelShape())
        .scaleEffect(panelScale, anchor: .top)
        .animation(state.isExpanded ? PanelLayout.expansionSpring : PanelLayout.collapseAnimation, value: state.isExpanded)
        .opacity(state.isExpanded || state.isCompact ? 1.0 : 0.0)
        // Collapsing, the black stays opaque until it has shrunk; fading with it read as a grey ghost.
        .animation(state.isExpanded ? PanelLayout.expansionSpring : PanelLayout.collapseFadeAnimation, value: state.isExpanded)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: state.isCompact)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            if !theme.material.hasNotchStrip, state.notchSize != .zero {
                let isShown = state.isExpanded && state.contentVisible
                NotchFrame(notchSize: state.notchSize)
                    .opacity(isShown ? 1 : 0)
                    .animation(.easeOut(duration: PanelLayout.contentFadeDuration), value: isShown)
            }
        }
        .onChange(of: !visibleClockWidgets.isEmpty, initial: true) { _, isNeeded in
            panelClock.setRunning(isNeeded)
        }
        .onChange(of: visibleClockWidgets.contains(.clock), initial: true) { _, showsClock in
            if showsClock {
                calendarEvents.start()
                calendarEvents.refreshIfNeeded(now: Date())
            }
        }
        .onAppear {
            TooltipManager.shared.setPresentationEnabled(!showsPanelSurface)
            if showDayPlansWidget { dayPlans.reload() }
        }
        .onChange(of: state.surface) { oldSurface, _ in
            TooltipManager.shared.setPresentationEnabled(!showsPanelSurface)
            if oldSurface == .clipboard {
                clipboardHistory.releaseCachedImages()
            }
        }
        .onChange(of: state.isExpanded) { _, isExpanded in
            if !isExpanded {
                mirror.stop()
            } else {
                if showDayPlansWidget { dayPlans.reload() }
            }
        }
        .onChange(of: state.isCompact) { _, isCompact in
            if isCompact {
                mirror.stop()
            }
        }
        .onChange(of: showDayPlansWidget) { _, isVisible in
            if isVisible { dayPlans.reload() }
        }
        .onChange(of: showMirrorWidget) { _, isVisible in
            if !isVisible {
                mirror.stop()
            }
        }
        .onDisappear {
            panelClock.stop()
            reminders.stop()
            mirror.stop()
        }
    }

    /// Clipboard History or the terminal covers the widgets.
    private var showsPanelSurface: Bool {
        state.surface != .widgets
    }

    private var panelScale: CGFloat {
        if state.isExpanded { return PanelLayout.expandedPanelScale }
        if state.isCompact { return 1.0 }
        return state.collapsedScale
    }

    private func visibleClockWidgets(in visibleWidgets: [BangBarWidget]) -> [BangBarWidget] {
        guard state.isExpanded, state.contentVisible, !showsPanelSurface else { return [] }
        return visibleWidgets.filter { [.clock, .moon, .countdown].contains($0) }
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
                hideArtwork: state.artworkHeroProgress != nil
            )
        }
    }

    @ViewBuilder
    private func pagedWidgets(_ pages: [[BangBarWidget]], hideExpandedArtwork: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            let currentPageWidth = PanelLayout.expandedWidth(for: pages[state.currentPage])
            pageLayer(page: 0, widgets: pages[0], currentPageWidth: currentPageWidth, hideExpandedArtwork: hideExpandedArtwork)

            if !pages[1].isEmpty {
                pageLayer(page: 1, widgets: pages[1], currentPageWidth: currentPageWidth, hideExpandedArtwork: hideExpandedArtwork)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: state.currentPage)
    }

    @ViewBuilder
    private func pageLayer(page: Int, widgets: [BangBarWidget], currentPageWidth: CGFloat, hideExpandedArtwork: Bool) -> some View {
        let isActive = state.isExpanded
            && state.contentVisible
            && !showsPanelSurface
            && state.currentPage == page
        widgetRow(
            for: widgets,
            hideExpandedArtwork: hideExpandedArtwork,
            isActive: isActive
        )
            .offset(x: pageLayerOffset(page: page, widgets: widgets, currentPageWidth: currentPageWidth))
    }

    private func pageLayerOffset(page: Int, widgets: [BangBarWidget], currentPageWidth: CGFloat) -> CGFloat {
        if page == state.currentPage {
            return 0
        } else if page > state.currentPage {
            // Appears to the right: must clear the currently visible page's own width,
            // regardless of how narrow this (still off-screen) page itself is.
            return currentPageWidth
        } else {
            // Appears to the left: must clear its own width, since it extends
            // rightward from its offset origin toward x = 0.
            return -PanelLayout.expandedWidth(for: widgets)
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: 6) {
            ForEach(0..<2, id: \.self) { page in
                Circle()
                    .fill(page == state.currentPage ? theme.accent : Color.white.opacity(0.25))
                    .frame(width: 5, height: 5)
            }
        }
    }

    @ViewBuilder
    private func widgetRow(
        for widgets: [BangBarWidget],
        hideExpandedArtwork: Bool,
        isActive: Bool
    ) -> some View {
        Group {
            if widgets.isEmpty {
                EmptyWidgetsView()
                    .frame(
                        width: PanelLayout.emptyWidgetWidth,
                        height: PanelLayout.nowPlayingWidgetHeight,
                        alignment: .center
                    )
            } else {
                HStack(spacing: PanelLayout.expandedWidgetSpacing) {
                    widgetContent(
                        for: widgets,
                        hideExpandedArtwork: hideExpandedArtwork,
                        isActive: isActive
                    )
                }
            }
        }
        .padding(.horizontal, PanelLayout.expandedHorizontalPadding)
        .padding(.top, state.topSafeInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func widgetContent(
        for widgets: [BangBarWidget],
        hideExpandedArtwork: Bool,
        isActive: Bool
    ) -> some View {
        Group {
            ForEach(Array(widgets.enumerated()), id: \.element) { index, widget in
                if index > 0 {
                    Divider()
                        .background(Color.white.opacity(0.2))
                        .frame(
                            width: PanelLayout.expandedDividerWidth,
                            height: PanelLayout.expandedDividerHeight
                        )
                }

                switch widget {
                case .nowPlaying:
                    Group {
                        if state.contentVisible {
                            NowPlayingWidget(
                                service: nowPlaying,
                                hideArtwork: hideExpandedArtwork,
                                isActive: isActive
                            )
                        } else {
                            EmptyView()
                        }
                    }
                    .frame(
                        width: PanelLayout.nowPlayingWidgetWidth,
                        height: PanelLayout.nowPlayingWidgetHeight,
                        alignment: .topLeading
                    )
                case .clock:
                    PanelClockReader(clock: panelClock) { date in
                        ClockWidget(
                            date: date,
                            calendarEvents: calendarEvents,
                            isPanelContentVisible: isActive
                        )
                        .onChange(of: date) { _, date in
                            // The shared clock also ticks for Moon/Countdown while this page is off-screen.
                            if isActive {
                                calendarEvents.refreshIfNeeded(now: date)
                            }
                        }
                    }
                        .frame(width: PanelLayout.clockWidgetWidth, alignment: .leading)
                case .moon:
                    PanelClockReader(clock: panelClock) { MoonWidget(date: $0) }
                        .frame(
                            width: PanelLayout.moonWidgetWidth,
                            height: PanelLayout.nowPlayingWidgetHeight,
                            alignment: .center
                        )
                case .pomodoro:
                    PomodoroWidget(service: pomodoro)
                case .countdown:
                    PanelClockReader(clock: panelClock) { CountdownWidget(service: countdown, date: $0) }
                case .reminders:
                    RemindersWidget(
                        service: reminders,
                        isPanelContentVisible: isActive
                    )
                        .frame(
                            width: PanelLayout.remindersWidgetWidth,
                            height: PanelLayout.nowPlayingWidgetHeight,
                            alignment: .topLeading
                        )
                case .mirror:
                    MirrorWidget(service: mirror, isActive: isActive)
                        .frame(
                            width: PanelLayout.mirrorWidgetWidth,
                            height: PanelLayout.mirrorWidgetHeight
                        )
                case .system:
                    SystemWidget(isActive: isActive)
                case .github:
                    GitHubWidget(contributions: githubContributions, isActive: isActive)
                case .aiUsage:
                    AIUsageWidget(service: aiUsage, agentStatus: agentStatus, isActive: isActive)
                case .companion:
                    EmptyView()
                case .habits:
                    HabitsWidget(
                        service: habits,
                        isPanelContentVisible: isActive
                    )
                case .translator:
                    TranslatorWidget(isPanelExpanded: state.isExpanded)
                case .dayPlans:
                    DayPlansWidget(
                        service: dayPlans,
                        isPanelContentVisible: isActive
                    )
                }
            }
        }
    }

    private func activeWidgetPages() -> [[BangBarWidget]] {
        let pageAssignments = BangBarSettings.widgetPages(from: widgetPagesRaw)
        let enabledWidgets = BangBarSettings.widgetOrder(from: widgetOrderRaw).filter(isWidgetVisible)
        let maximumWidth = PanelLayout.maximumExpandedWidth(on: NSScreen.main)
        return [0, 1].map { page in
            PanelLayout.widgetsThatFit(
                enabledWidgets.filter { (pageAssignments[$0.rawValue] ?? 0) == page },
                maximumWidth: maximumWidth
            )
        }
    }

    private func isWidgetVisible(_ widget: BangBarWidget) -> Bool {
        switch widget {
        case .nowPlaying:
            return showNowPlayingWidget
        case .clock:
            return showClockWidget
        case .moon:
            return showMoonWidget
        case .pomodoro:
            return showPomodoroWidget
        case .countdown:
            return showCountdownWidget
        case .reminders:
            return showRemindersWidget
        case .mirror:
            return showMirrorWidget
        case .system:
            return showSystemWidget
        case .github:
            return showGitHubWidget
        case .aiUsage:
            return showAIUsageWidget
        case .companion:
            return false
        case .habits:
            return showHabitsWidget
        case .translator:
            return showTranslatorWidget
        case .dayPlans:
            return showDayPlansWidget
        }
    }
}

private struct PanelClockReader<Content: View>: View {
    @ObservedObject var clock: PanelClock
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        content(clock.date)
    }
}

@MainActor
private final class PanelClock: ObservableObject {
    @Published private(set) var date = Date()

    private var timer: Timer?

    deinit {
        timer?.invalidate()
    }

    /// Ticks on each minute boundary: every widget reading the clock shows minutes at most.
    func setRunning(_ isRunning: Bool) {
        guard isRunning != (timer != nil) else { return }
        stop()
        guard isRunning else { return }

        date = Date()
        let nextMinute = Calendar.current.nextDate(after: date, matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? date
        let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.date = Date()
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

private struct EmptyWidgetsView: View {
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.42))

            Text("Widgets are disabled")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
