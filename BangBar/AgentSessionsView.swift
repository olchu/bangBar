import SwiftUI

/// The AI Usage widget's second column while agent status is on: the sessions, most urgent first.
struct AgentSessionsColumn: View {
    static let maximumRows = 4

    @ObservedObject var service: AgentStatusService
    let accentColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(symbol: "sparkles", title: "Agents", accentColor: accentColor)

            if service.sessions.isEmpty {
                Text("No agents running")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(service.sessions.prefix(Self.maximumRows)) { session in
                    AgentSessionRow(session: session, accentColor: accentColor) { service.focus(session) }
                }
                if service.sessions.count > Self.maximumRows {
                    Text("+\(service.sessions.count - Self.maximumRows) more")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
        }
        .frame(width: PanelLayout.agentSessionsColumnWidth, height: PanelLayout.nowPlayingWidgetHeight, alignment: .topLeading)
    }
}

private struct AgentSessionRow: View {
    let session: AgentSession
    let accentColor: Color
    let onFocus: () -> Void

    private var symbolColor: Color {
        switch session.state {
        case .waiting: accentColor
        case .working: .white.opacity(0.6)
        case .finished(let failed): failed ? .orange : .green.opacity(0.85)
        }
    }

    var body: some View {
        Button(action: onFocus) {
            HStack(spacing: 6) {
                Image(systemName: session.state.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.project)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(session.agent.title) · \(session.state.title)")
                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 19)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(session.bundleID == nil && session.bangBarTab == nil ? session.project : "Bring \(session.project)'s terminal to the front")
    }
}
