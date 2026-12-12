import Foundation

@main
struct DayPlanServiceTests {
    @MainActor
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Belgrade")!
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayplans-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storageURL = directory.appendingPathComponent("plans.json")
        let clock = Clock(calendar: calendar)
        clock.now = clock.date(2026, 12, 12, hour: 10)

        func makeService() -> DayPlanService {
            DayPlanService(storageURL: storageURL, calendar: calendar, now: { clock.now })
        }

        var service = makeService()
        let future = clock.date(2026, 12, 14)
        let plan = service.addPlan(title: "Future task", date: future)
        expect(plan?.date == "2026-12-14", "future plan is stored under its own day")
        expect(service.todaysItems.isEmpty, "future plan is not shown today")

        clock.advance(days: 1)
        service = makeService()
        expect(service.items.map(\.date) == ["2026-12-14"], "relaunch the day before keeps the future date")

        clock.advance(days: 1)
        service.refreshDay()
        expect(service.todaysItems.map(\.title) == ["Future task"], "day change shows the plan on its day")

        service = makeService()
        expect(service.todaysItems.map(\.title) == ["Future task"], "relaunch on the day shows the plan")
        print("PASS: future plans")

        clock.now = clock.date(2026, 12, 20, hour: 9)
        service = makeService()
        expect(service.todaysItems.map(\.title) == ["Future task"], "missed incomplete plan rolls over to today")
        print("PASS: rollover")

        try? Data("{\"version\": 2, \"items\": [".utf8).write(to: storageURL)
        service.syncFromStorageIfChanged()
        expect(service.items.count == 1, "a half-written file does not wipe loaded plans")
        service.addPlan(title: "Added after a bad read", date: clock.now)
        service = makeService()
        expect(
            Set(service.items.map(\.title)) == ["Future task", "Added after a bad read"],
            "saving after a bad read keeps earlier plans"
        )
        print("PASS: unreadable file")

        try? FileManager.default.removeItem(at: storageURL)
        service.syncFromStorageIfChanged()
        expect(service.items.count == 2, "a missing file does not wipe loaded plans")
        print("PASS: missing file")

        service.togglePlanCompletion(service.items[0])
        let otherMac = makeService()
        let shared = service.addPlan(title: "Added on this Mac", date: clock.date(2026, 12, 25))
        otherMac.togglePlanCompletion(otherMac.items[0])
        clock.advance(days: 1)
        otherMac.refreshDay()
        service = makeService()
        expect(service.items.contains { $0.id == shared?.id }, "another copy saving later keeps the new plan")
        expect(service.items.first { $0.id == shared?.id }?.date == "2026-12-25", "the new plan keeps its future day")
        print("PASS: two writers")
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}

private final class Clock {
    let calendar: Calendar
    var now = Date()

    init(calendar: Calendar) {
        self.calendar = calendar
    }

    func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func advance(days: Int) {
        now = calendar.date(byAdding: .day, value: days, to: now)!
    }
}
