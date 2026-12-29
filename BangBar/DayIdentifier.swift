import AppKit
import Combine
import Foundation

/// Calendar days as `yyyy-MM-dd`, the key Day Plans and Habits store their records under.
enum DayIdentifier {
    static func string(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(padded(components.year ?? 0, to: 4))-\(padded(components.month ?? 0, to: 2))-\(padded(components.day ?? 0, to: 2))"
    }

    private static func padded(_ number: Int, to length: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(length - digits.count, 0)) + digits
    }

    static func date(from identifier: String, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        let parts = identifier.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Fires on the main run loop whenever "today" may have changed: midnight, a time zone or a clock change,
    /// or waking from sleep, since a midnight slept through is not reliably reported.
    static var changes: AnyPublisher<Void, Never> {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange]
        let wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        return Publishers.MergeMany(names.map { center.publisher(for: $0) } + [wake])
            .map { _ in () }
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
    }
}
