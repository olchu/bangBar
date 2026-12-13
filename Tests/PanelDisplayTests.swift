import CoreGraphics
import Foundation

@main
struct PanelDisplayTests {
    static func main() {
        let macBook = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rightMonitor = CGRect(x: 1512, y: -200, width: 2560, height: 1440)
        let aboveMonitor = CGRect(x: -300, y: 982, width: 1920, height: 1080)

        func choose(_ mode: PanelDisplay, frames: [CGRect], builtIn: Int?, pointer: CGPoint, window: CGRect? = nil, panel: CGRect? = nil) -> Int? {
            PanelDisplayChoice.index(
                for: mode,
                in: .init(frames: frames, builtInIndex: builtIn, pointer: pointer, activeWindow: window, panel: panel)
            )
        }

        let both = [macBook, rightMonitor]
        let onMonitor = CGPoint(x: 2500, y: 600)
        let onMacBook = CGPoint(x: 700, y: 900)

        expect(choose(.pointer, frames: both, builtIn: 0, pointer: onMonitor) == 1, "pointer: the display under the pointer")
        expect(choose(.pointer, frames: both, builtIn: 0, pointer: onMacBook) == 0, "pointer: back on the MacBook")
        expect(choose(.pointer, frames: both, builtIn: 0, pointer: CGPoint(x: -50, y: -50)) == 0, "pointer off every display: the primary one")

        let windowOnMonitor = CGRect(x: 1800, y: 100, width: 1200, height: 800)
        let windowAcross = CGRect(x: 1100, y: 100, width: 800, height: 600)
        expect(choose(.activeWindow, frames: both, builtIn: 0, pointer: onMacBook, window: windowOnMonitor) == 1,
               "active window: its display, wherever the pointer is")
        expect(choose(.activeWindow, frames: both, builtIn: 0, pointer: onMonitor, window: windowAcross) == 0,
               "active window across two displays: the one holding most of it")
        expect(choose(.activeWindow, frames: both, builtIn: 0, pointer: onMonitor, window: nil) == 1,
               "no active window (Finder desktop): the pointer's display")

        expect(choose(.builtIn, frames: both, builtIn: 0, pointer: onMonitor) == 0, "built-in: the MacBook even with the pointer elsewhere")
        expect(choose(.builtIn, frames: [rightMonitor, macBook], builtIn: 1, pointer: onMonitor) == 1,
               "built-in: found when the external display is the primary one")
        expect(choose(.builtIn, frames: [rightMonitor], builtIn: nil, pointer: onMonitor) == 0, "lid closed: the primary display stands in")

        let three = [macBook, rightMonitor, aboveMonitor]
        expect(choose(.pointer, frames: three, builtIn: 0, pointer: CGPoint(x: 500, y: 1500)) == 2, "a display above the MacBook")
        expect(choose(.pointer, frames: [], builtIn: nil, pointer: onMacBook) == nil, "no displays at all")
        let panelOnMonitor = CGRect(x: 2500, y: 1100, width: 620, height: 140)
        expect(choose(.pointer, frames: both, builtIn: 0, pointer: onMacBook, panel: panelOnMonitor) == 1,
               "pointer: the compact strip stays on the display where the panel was")
        expect(choose(.activeWindow, frames: both, builtIn: 0, pointer: onMacBook, window: nil, panel: panelOnMonitor) == 0,
               "active window ignores where the panel was")

        let stacked = [macBook, aboveMonitor]
        expect(choose(.pointer, frames: stacked, builtIn: 0, pointer: CGPoint(x: 700, y: 982)) == 0,
               "the MacBook's top edge belongs to the MacBook, where its hover zone is")
        expect(choose(.pointer, frames: stacked, builtIn: 0, pointer: CGPoint(x: 700, y: 982.5)) == 1, "just above it: the upper display")

        expect(PanelDisplayChoice.allowsHover(onDisplay: 1, mode: .pointer, builtInIndex: 0), "pointer: hover on any display")
        expect(PanelDisplayChoice.allowsHover(onDisplay: 1, mode: .activeWindow, builtInIndex: 0), "active window: hover on any display")
        expect(!PanelDisplayChoice.allowsHover(onDisplay: 1, mode: .builtIn, builtInIndex: 0), "built-in: no hover on the external display")
        expect(PanelDisplayChoice.allowsHover(onDisplay: 0, mode: .builtIn, builtInIndex: 0), "built-in: hover on the MacBook")
        expect(PanelDisplayChoice.allowsHover(onDisplay: 0, mode: .builtIn, builtInIndex: nil), "lid closed: hover on the primary display")
        print("PASS: display choice")
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}
