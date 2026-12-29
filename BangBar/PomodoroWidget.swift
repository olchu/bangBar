import Combine
import SwiftUI

struct PomodoroWidget: View {
    @ObservedObject var service: PomodoroService
    let isActive: Bool

    var body: some View {
        ZStack {
            Button(action: service.togglePlayPause) {
                Color.clear
                    .frame(width: PanelLayout.pomodoroWidgetWidth, height: PanelLayout.pomodoroWidgetWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            PomodoroFace(service: service, isActive: isActive)
                .allowsHitTesting(false)

            Button(action: service.reset) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.6)
                    .onEnded { _ in
                        service.resetIncludingCycles()
                    }
            )
            .help("Reset timer. Long press to reset cycles.")
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, -8)
            .padding(.bottom, 6)

            Button(action: service.togglePlayPause) {
                Image(systemName: service.isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, -8)
            .padding(.bottom, 6)
        }
        .frame(width: PanelLayout.pomodoroWidgetWidth, height: PanelLayout.pomodoroWidgetWidth)
    }
}

/// The ring and the time within it.
private struct PomodoroFace: View {
    @ObservedObject var service: PomodoroService
    let isActive: Bool
    @Environment(\.panelTheme.accent) private var accentColor

    private let tickCount = 72
    private let outerRadius: CGFloat = 51

    private var pomodoroInCycle: Int {
        let rounds = service.pomodorosBeforeLongBreak
        if service.sessionType == .work {
            return service.completedPomodoros % rounds + 1
        }
        let mod = service.completedPomodoros % rounds
        return mod == 0 ? rounds : mod
    }

    var body: some View {
        ZStack {
            PomodoroProgressReader(service: service, tickCount: tickCount, isActive: isActive) { activeTicks in
                PomodoroTickRing(
                    activeTicks: activeTicks,
                    tickCount: tickCount,
                    outerRadius: outerRadius,
                    accentColor: accentColor
                )
            }

            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(service.isRunning ? accentColor : accentColor.opacity(0.45))
                        .frame(width: 5, height: 5)

                    Text(service.sessionLabel.uppercased())
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(service.isRunning ? accentColor : accentColor.opacity(0.45))
                }

                PomodoroTimeText(text: "00:00", isRunning: service.isRunning)
                    .hidden()
                    .frame(maxWidth: .infinity)
                    .overlay {
                        PanelIsland(takesClicks: false) {
                            // Behind the compact strip the widget lives on, but does not tick.
                            if isActive {
                                PomodoroTimeReader(service: service, countdown: service.countdown)
                            } else {
                                PomodoroTimeText(text: service.timeString, isRunning: service.isRunning)
                            }
                        }
                    }

                Text("\(pomodoroInCycle) / \(service.pomodorosBeforeLongBreak)")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                    .offset(y: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PomodoroTimeReader: View {
    @ObservedObject var service: PomodoroService
    @ObservedObject var countdown: PomodoroCountdown

    var body: some View {
        PomodoroTimeText(text: service.timeString, isRunning: service.isRunning)
    }
}

private struct PomodoroTimeText: View {
    let text: String
    let isRunning: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 26, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(isRunning ? 0.94 : 0.52))
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// Reads the countdown in whole ticks rather than progress, so a passing second leaves the rings, and the compact
/// ring's shadow, untouched until the next tick lights up.
private struct PomodoroProgressReader<Ring: View>: View {
    @ObservedObject var service: PomodoroService
    let tickCount: Int
    var isActive = true
    @ViewBuilder let ring: (_ activeTicks: Int) -> Ring
    @State private var activeTicks: Int?

    var body: some View {
        ring(activeTicks ?? service.activeTicks(of: tickCount))
            .onReceive(isActive ? service.countdown.$secondsRemaining.eraseToAnyPublisher() : Empty().eraseToAnyPublisher()) { secondsRemaining in
                let ticks = service.activeTicks(of: tickCount, secondsRemaining: secondsRemaining)
                if ticks != activeTicks { activeTicks = ticks }
            }
    }
}

struct CompactPomodoroWidget: View {
    @ObservedObject var service: PomodoroService
    @Environment(\.panelTheme.accent) private var accentColor

    private let tickCount = 28

    var body: some View {
        GeometryReader { geo in
            let horizontalPadding = PanelLayout.compactHorizontalPadding
            let iconSize = min(max(geo.size.height - 12, 20), 30)
            let hasEnoughSpace = geo.size.width >= horizontalPadding * 2 + 96

            HStack {
                VStack(alignment: .center, spacing: 1) {
                    CompactPomodoroTimeText(text: "00:00", isRunning: service.isRunning)
                        .hidden()
                        .frame(maxWidth: .infinity)
                        .overlay {
                            PanelIsland(takesClicks: false) {
                                CompactPomodoroTimeReader(service: service, countdown: service.countdown)
                            }
                        }

                    Text(service.sessionLabel)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                }
                .frame(width: 44, height: geo.size.height, alignment: .center)
                .opacity(hasEnoughSpace ? 1.0 : 0.0)

                Spacer(minLength: 56)

                PomodoroProgressReader(service: service, tickCount: tickCount) { activeTicks in
                    CompactPomodoroProgressRing(activeTicks: activeTicks, accentColor: accentColor, tickCount: tickCount)
                }
                .frame(width: iconSize, height: iconSize)
                .shadow(color: accentColor.opacity(0.22), radius: 5)
                .opacity(hasEnoughSpace ? 1.0 : 0.0)
                .accessibilityLabel(service.sessionLabel)
            }
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct CompactPomodoroTimeReader: View {
    @ObservedObject var service: PomodoroService
    @ObservedObject var countdown: PomodoroCountdown

    var body: some View {
        CompactPomodoroTimeText(text: service.timeString, isRunning: service.isRunning)
    }
}

private struct CompactPomodoroTimeText: View {
    let text: String
    let isRunning: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(isRunning ? 0.95 : 0.56))
            .monospacedDigit()
            .lineLimit(1)
    }
}

private extension PomodoroService {
    func activeTicks(of tickCount: Int, secondsRemaining: Int? = nil) -> Int {
        let progress = progress(secondsRemaining: secondsRemaining ?? self.secondsRemaining)
        return (0..<tickCount).count(where: { Double($0) / Double(tickCount) < progress })
    }
}

private struct PomodoroTickRing: View {
    let activeTicks: Int
    let tickCount: Int
    let outerRadius: CGFloat
    let accentColor: Color

    var body: some View {
        // Two shapes rather than a view per tick: a lit tick is longer as well as brighter.
        ZStack {
            PomodoroTicks(range: 0..<activeTicks, tickCount: tickCount, radius: outerRadius, size: CGSize(width: 2, height: 7))
                .fill(accentColor)
            PomodoroTicks(range: activeTicks..<tickCount, tickCount: tickCount, radius: outerRadius, size: CGSize(width: 2, height: 5))
                .fill(accentColor.opacity(0.18))
        }
    }
}

/// Some of the ticks of a ring, clockwise from the left; `radius` runs to the middle of a tick.
private struct PomodoroTicks: Shape {
    let range: Range<Int>
    let tickCount: Int
    let radius: CGFloat
    let size: CGSize

    func path(in rect: CGRect) -> Path {
        let tick = Path(
            roundedRect: CGRect(x: -size.width / 2, y: -radius - size.height / 2, width: size.width, height: size.height),
            cornerRadius: 1,
            style: .continuous
        )
        return Path { path in
            for index in range {
                let angle = Angle.degrees(Double(index) / Double(tickCount) * 360 - 90)
                path.addPath(tick, transform: CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: angle.radians))
            }
        }
    }
}

private struct CompactPomodoroProgressRing: View {
    let activeTicks: Int
    let accentColor: Color
    let tickCount: Int

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = max(size / 2 - 3, 1)

            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.12))

                PomodoroTicks(range: 0..<activeTicks, tickCount: tickCount, radius: radius, size: CGSize(width: 1.5, height: 4.5))
                    .fill(accentColor)
                PomodoroTicks(range: activeTicks..<tickCount, tickCount: tickCount, radius: radius, size: CGSize(width: 1.5, height: 3.5))
                    .fill(accentColor.opacity(0.2))

                Circle()
                    .fill(accentColor.opacity(0.85))
                    .frame(width: max(size * 0.26, 5), height: max(size * 0.26, 5))
            }
        }
    }
}
