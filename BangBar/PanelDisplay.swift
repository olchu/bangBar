import CoreGraphics

/// Settings › General › Display: where the panel, the compact strip and the notices appear with several displays.
nonisolated enum PanelDisplay: String, CaseIterable {
    case pointer
    case activeWindow
    case builtIn

    var title: String {
        switch self {
        case .pointer: "Pointer"
        case .activeWindow: "Active window"
        case .builtIn: "Built-in"
        }
    }

    var summary: String {
        switch self {
        case .pointer: "With several displays, the panel opens at the top of whichever display the pointer is on, and notices appear there too."
        case .activeWindow: "The panel opens at the top of any display; the compact strip and notices follow the display with the frontmost window."
        case .builtIn: "The panel, the compact strip and notices stay on the built-in display; the top of other displays does nothing."
        }
    }
}

/// The choice itself, on plain display frames, so it can be tested without extra monitors.
nonisolated enum PanelDisplayChoice {
    struct Displays {
        /// Global Cocoa coordinates; the first is the primary display, as in `NSScreen.screens`.
        var frames: [CGRect]
        var builtInIndex: Int?
        var pointer: CGPoint
        var activeWindow: CGRect?
        /// The panel window's frame, kept while it is hidden: with Pointer, the compact strip stays where the panel was.
        var panel: CGRect?
    }

    /// The display for what appears by itself: the compact strip, notices, the terminal shortcut.
    static func index(for mode: PanelDisplay, in displays: Displays) -> Int? {
        guard !displays.frames.isEmpty else { return nil }
        let pointerIndex = displays.frames.firstIndex { contains($0, displays.pointer) } ?? 0
        switch mode {
        case .pointer:
            return displays.panel.flatMap { largestOverlap(with: $0, in: displays.frames) } ?? pointerIndex
        case .activeWindow:
            return displays.activeWindow.flatMap { largestOverlap(with: $0, in: displays.frames) } ?? pointerIndex
        case .builtIn:
            // With the lid closed there is no built-in display; the primary one stands in.
            return displays.builtInIndex ?? 0
        }
    }

    /// Hovering the top of a display opens the panel there, except on other displays with Built-in.
    static func allowsHover(onDisplay index: Int, mode: PanelDisplay, builtInIndex: Int?) -> Bool {
        mode != .builtIn || index == builtInIndex ?? 0
    }

    /// The display holding most of the rectangle, as macOS decides which display a window is on.
    private static func largestOverlap(with rect: CGRect, in frames: [CGRect]) -> Int? {
        let areas = frames.map { frame in
            let overlap = frame.intersection(rect)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return nil }
        return best
    }

    /// `NSMouseInRect` for unflipped coordinates, as `NSScreen.containing` uses: a display's top edge belongs to it,
    /// where the hover zone is, not to a display stacked above.
    private static func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
        point.x >= frame.minX && point.x < frame.maxX && point.y > frame.minY && point.y <= frame.maxY
    }
}
