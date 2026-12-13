import SwiftUI
import AppKit

struct PanelTopBar: View {
    @Binding var surface: PanelSurface
    /// Not observed here: only the terminal tab bar and copy button read it.
    let terminal: TerminalSessionService
    let onCloseTerminal: () -> Void
    @Binding var clipboardFilter: ClipboardHistoryFilter
    let width: CGFloat
    let height: CGFloat
    let notchWidth: CGFloat
    /// Not observed: only the clipboard controls below read it, and only while the history is shown.
    let clipboardHistory: ClipboardHistoryService
    let fileShelf: FileShelfService
    let onOpenSettings: () -> Void
    @Environment(\.panelTheme.accent) private var accentColor
    @AppStorage(BangBarSettings.Key.clipboardButtonPosition) private var clipboardButtonPositionRaw = ClipboardButtonPosition.nearNotch.rawValue

    private var showsClipboardHistory: Bool {
        surface == .clipboard
    }

    private var clipboardButtonPosition: ClipboardButtonPosition {
        ClipboardButtonPosition(rawValue: clipboardButtonPositionRaw) ?? .nearNotch
    }

    var body: some View {
        let leftZoneWidth = max(
            (width - notchWidth) / 2 - 8,
            20
        )

        ZStack {
            if surface == .terminal {
                TerminalTabBar(service: terminal, accentColor: accentColor)
                    .frame(width: max(leftZoneWidth - PanelLayout.topBarHorizontalPadding, 20), alignment: .leading)
                    .padding(.leading, PanelLayout.topBarHorizontalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            } else {
                clipboardControls(leftZoneWidth: leftZoneWidth)
            }

            // On a narrow terminal the labeled Copy output would run under the notch; its icon takes less room.
            ViewThatFits(in: .horizontal) {
                trailingButtons(labelsCopyOutput: true)
                trailingButtons(labelsCopyOutput: false)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.trailing, PanelLayout.topBarHorizontalPadding)
            .frame(width: leftZoneWidth, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(width: width, alignment: .center)
        .frame(height: height)
        .contentShape(.rect)
    }

    private func trailingButtons(labelsCopyOutput: Bool) -> some View {
        HStack(spacing: 10) {
            if surface == .fileShelf {
                FileShelfClearButton(service: fileShelf, accentColor: accentColor)
                    .transition(.opacity)
            } else if showsClipboardHistory {
                ClipboardClearButton(service: clipboardHistory, accentColor: accentColor)
                    .transition(.opacity)
            } else if surface == .terminal {
                TerminalCopyOutputButton(service: terminal, accentColor: accentColor, showsTitle: labelsCopyOutput)
            }

            if surface != .terminal {
                fileShelfToggleButton
            }

            PanelTopBarButton(systemImage: "gearshape", help: "Settings", action: onOpenSettings)

            if surface == .terminal {
                PanelTopBarButton(systemImage: "xmark", help: "Close terminal", action: onCloseTerminal)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func clipboardControls(leftZoneWidth: CGFloat) -> some View {
        if clipboardButtonPosition == .nearNotch {
            HStack(spacing: 9) {
                if showsClipboardHistory {
                    historyControls
                    toolbarDivider
                }

                clipboardToggleButton
            }
            .frame(width: leftZoneWidth, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 9) {
                clipboardToggleButton

                if showsClipboardHistory {
                    toolbarDivider
                    historyControls
                }
            }
            .padding(.leading, PanelLayout.topBarHorizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var clipboardToggleButton: some View {
        surfaceToggle(.clipboard, systemImage: showsClipboardHistory ? "square.grid.2x2" : "clipboard", help: "Clipboard history")
    }

    private var fileShelfToggleButton: some View {
        surfaceToggle(.fileShelf, systemImage: "tray.full", help: "File shelf")
    }

    private func surfaceToggle(_ target: PanelSurface, systemImage: String, help: String) -> some View {
        PanelTopBarButton(
            systemImage: systemImage,
            help: surface == target ? "Show widgets" : help,
            isActive: surface == target
        ) {
            withAnimation(.easeOut(duration: 0.18)) {
                surface = surface == target ? .widgets : target
            }
        }
    }

    private var historyControls: some View {
        HStack(spacing: 9) {
            HStack(spacing: 2) {
                ForEach(ClipboardHistoryFilter.allCases) { itemFilter in
                    filterTab(itemFilter)
                }
            }

            toolbarDivider
            ImageGroupControl(service: clipboardHistory, clipboardFilter: $clipboardFilter, accentColor: accentColor)
        }
        .transition(.opacity.combined(with: .move(edge: clipboardButtonPosition == .nearNotch ? .trailing : .leading)))
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 12)
    }

    private func filterTab(_ itemFilter: ClipboardHistoryFilter) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                clipboardFilter = itemFilter
            }
        } label: {
            PanelTopBarTabLabel(isSelected: clipboardFilter == itemFilter, accentColor: accentColor) {
                Text(itemFilter.rawValue)
            }
            .padding(.horizontal, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct ClipboardClearButton: View {
    @ObservedObject var service: ClipboardHistoryService
    let accentColor: Color

    var body: some View {
        PanelClearButton(isEmpty: service.items.isEmpty, accentColor: accentColor, action: service.clear)
    }
}

private struct FileShelfClearButton: View {
    @ObservedObject var service: FileShelfService
    let accentColor: Color

    var body: some View {
        PanelClearButton(isEmpty: service.files.isEmpty, accentColor: accentColor, action: service.clear)
            .help("Remove all files from the shelf; your files stay where they are, only its copies of dropped images and links are deleted")
    }
}

private struct PanelClearButton: View {
    let isEmpty: Bool
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        PanelTopBarTextButton(title: "Clear", systemImage: "trash", accentColor: accentColor, action: action)
            .disabled(isEmpty)
            .opacity(isEmpty ? 0.35 : 1)
    }
}

/// A top-bar action with a label, in the accent: Clear, Copy output.
struct PanelTopBarTextButton: View {
    let title: String
    let systemImage: String
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(accentColor.opacity(0.9))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ImageGroupControl: View {
    @ObservedObject var service: ClipboardHistoryService
    @Binding var clipboardFilter: ClipboardHistoryFilter
    let accentColor: Color

    var body: some View {
        if let activeGroupName = service.activeGroup?.name {
            HStack(spacing: 6) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 5, height: 5)

                Text("\(activeGroupName) · \(service.activeGroupItemCount)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)

                Button("Stop", action: service.stopCollecting)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Color.white.opacity(0.055))
            .clipShape(.rect(cornerRadius: 6))
        } else {
            Button {
                clipboardFilter = .images
                service.startNewGroup()
            } label: {
                Label("New Image Group", systemImage: "photo.badge.plus")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.58))
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(Color.white.opacity(0.055))
                    .clipShape(.rect(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
    }
}

/// An icon button in the panel's top bar.
struct PanelTopBarButton: View {
    let systemImage: String
    let help: String
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(isActive ? 0.92 : 0.56))
                .frame(width: 20, height: 20)
                .background(isActive ? Color.white.opacity(0.08) : Color.clear)
                .clipShape(.rect(cornerRadius: 6))
        }
        .help(help)
        .buttonStyle(PanelTopBarButtonStyle())
    }
}

/// A top-bar tab title, accent-colored and underlined when selected: Clipboard filters and terminal tabs.
struct PanelTopBarTabLabel<Content: View>: View {
    let isSelected: Bool
    let accentColor: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(isSelected ? accentColor : Color.white.opacity(0.5))
                .frame(height: 18)

            Rectangle()
                .fill(isSelected ? accentColor : Color.clear)
                .frame(height: 2)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct PanelTopBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.58 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
