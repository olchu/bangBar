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

        testMerging(clock: clock, makeService: makeService, storageURL: storageURL)
    }

    @MainActor
    static func testMerging(clock: Clock, makeService: () -> DayPlanService, storageURL: URL) {
        try? FileManager.default.removeItem(at: storageURL)
        let service = makeService()
        let call = service.addPlan(title: "Call", date: clock.now)!
        let doomed = service.addPlan(title: "Doomed", date: clock.now)!
        let beforeChanges = try! Data(contentsOf: storageURL)
        clock.now += 60
        service.togglePlanCompletion(call)
        service.deletePlan(doomed)
        let afterChanges = try! Data(contentsOf: storageURL)

        // The other Mac saves the copy it had before the plan was completed here.
        clock.advance(days: 1)
        try? beforeChanges.write(to: storageURL)
        service.refreshDay()
        expect(service.items.map(\.isCompleted) == [true], "a stale copy does not reopen a completed plan or bring back a deleted one")
        expect(makeService().items.map(\.isCompleted) == [true], "the change is saved again")

        let decoder = JSONDecoder()
        let old = try! decoder.decode(DayPlanData.self, from: beforeChanges)
        let new = try! decoder.decode(DayPlanData.self, from: afterChanges)
        expect(old.merging(new).items == new.items && new.merging(old).items == new.items, "copies merge the same both ways")

        clock.now += 60
        service.togglePlanCompletion(service.items[0])
        expect(makeService().items.map(\.isCompleted) == [false], "a plan can be reopened")

        var legacyOpen = old
        legacyOpen.deleted = nil
        for index in legacyOpen.items.indices { legacyOpen.items[index].modifiedAt = nil }
        var legacyDone = legacyOpen
        legacyDone.items[0].isCompleted = true
        legacyDone.items.append(DayPlanItem(id: UUID(), title: "Long gone", date: "2026-01-01"))
        let merged = legacyOpen.merging(legacyDone)
        expect(merged.items.map(\.isCompleted) == [true, false], "without change dates a completed plan stays completed")

        let written = try? Data(contentsOf: storageURL)
        clock.advance(days: 1)
        service.refreshDay()
        expect(service.todaysItems.count == 1, "an open plan moves to the new day")
        expect(written == (try? Data(contentsOf: storageURL)), "moving to a new day does not save the file")
        print("PASS: copies from two Macs")
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}

final class Clock {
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
