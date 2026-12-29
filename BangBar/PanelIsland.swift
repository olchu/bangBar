import SwiftUI

/// Hosts the part of a widget that changes by itself every second or two in a hosting view of its own: within the
/// panel's view tree, each change lays out every widget again. Takes the size it is offered.
struct PanelIsland<Content: View>: View {
    var takesClicks = true
    @ViewBuilder let content: Content
    @Environment(\.panelTheme) private var theme

    var body: some View {
        PanelIslandHost(content: content.environment(\.panelTheme, theme), takesClicks: takesClicks)
    }
}

private struct PanelIslandHost<Content: View>: NSViewRepresentable {
    let content: Content
    let takesClicks: Bool

    func makeNSView(context: Context) -> PanelIslandHostingView<Content> {
        let view = PanelIslandHostingView(rootView: content)
        view.sizingOptions = []
        view.safeAreaRegions = []
        return view
    }

    func updateNSView(_ view: PanelIslandHostingView<Content>, context: Context) {
        view.rootView = content
        view.takesClicks = takesClicks
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PanelIslandHostingView<Content>, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

private final class PanelIslandHostingView<Content: View>: NSHostingView<Content> {
    var takesClicks = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        takesClicks ? super.hitTest(point) : nil
    }

    /// The panel is rarely key, and a click has to work regardless.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
