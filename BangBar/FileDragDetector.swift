import AppKit

/// Tells a drag of files, images or links from other drags (a window, a text selection), from the global drag
/// events alone: drags send no mouse-moved events, and their content is only visible on the drag pasteboard.
final class FileDragDetector {
    private let pasteboard: NSPasteboard
    /// The change count at the last mouse-up: a drag that has not changed it carries no new content.
    private var changeCountAtMouseUp: Int
    private var hasDragged = false
    private var resyncsOnNextMove = false
    private(set) var isDraggingFiles = false

    init(pasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        self.pasteboard = pasteboard
        changeCountAtMouseUp = pasteboard.changeCount
    }

    /// Called for every drag event. The pasteboard is read only near the panel and only until the drag is classified.
    func update(isNearPanel: @autoclosure () -> Bool) -> Bool {
        hasDragged = true
        guard !isDraggingFiles, isNearPanel(), pasteboard.changeCount != changeCountAtMouseUp else { return isDraggingFiles }
        isDraggingFiles = pasteboard.availableType(from: FileShelfImporter.draggedTypes) != nil
        if !isDraggingFiles {
            changeCountAtMouseUp = pasteboard.changeCount
        }
        return isDraggingFiles
    }

    /// Ends the drag. A plain click reads nothing from the pasteboard.
    func mouseUp() {
        guard hasDragged else { return }
        hasDragged = false
        isDraggingFiles = false
        resyncsOnNextMove = false
        changeCountAtMouseUp = pasteboard.changeCount
    }

    /// A press in BangBar's own window may start a drag out of the shelf, whose events the global monitor never
    /// sees; the next pointer move takes the pasteboard it left as seen, so a later window drag does not count.
    func ownMouseDown() {
        resyncsOnNextMove = true
    }

    func mouseMoved() {
        guard resyncsOnNextMove else { return }
        resyncsOnNextMove = false
        changeCountAtMouseUp = pasteboard.changeCount
    }
}
