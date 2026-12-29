import Combine
import Foundation

struct HabitDefinition: Codable, Hashable, Identifiable {
    let id: UUID
    var title: String
    var sortOrder: Int
    var creationDay: String
}

struct HabitDayRecord: Codable, Hashable, Identifiable {
    var day: String
    var completedHabitIDs: Set<UUID>

    var id: String { day }
}

struct HabitDaySummary: Identifiable {
    let day: String
    let date: Date
    let completedCount: Int
    let eligibleCount: Int

    var id: String { day }
    var completionRate: Double {
        guard eligibleCount > 0 else { return 0 }
        return Double(completedCount) / Double(eligibleCount)
    }
}

struct HabitStatistics {
    let currentStreak: Int
    let bestStreak: Int
    let thirtyDayRate: Double
}

struct HabitCompletionSummary {
    let completedCount: Int
    let eligibleCount: Int

    var completionRate: Double {
        guard eligibleCount > 0 else { return 0 }
        return Double(completedCount) / Double(eligibleCount)
    }
}

enum HabitDayState {
    case ineligible
    case incomplete
    case complete
}

@MainActor
final class HabitService: ObservableObject {
    static let shared = HabitService()

    @Published private(set) var habits: [HabitDefinition] = []
    @Published private(set) var records: [String: HabitDayRecord] = [:] {
        didSet { recentCompletionsCache = nil }
    }
    @Published private(set) var currentDay = ""

    private struct StoredData: Codable {
        var version: Int
        var habits: [HabitDefinition]
        var records: [HabitDayRecord]
    }

    private static let storageVersion = 1
    private static let retentionDays = 365

    private let defaults: UserDefaults
    private let calendar = Calendar.autoupdatingCurrent
    private var cancellables: Set<AnyCancellable> = []
    private var recentDaysCache: RecentDays? {
        didSet { recentCompletionsCache = nil }
    }
    private var recentCompletionsCache: [Set<UUID>]?

    /// The retained days up to today, newest first, with their record keys. Views ask for the same days hundreds of
    /// times per render, and calendar arithmetic is most of the cost.
    private struct RecentDays {
        let calendar: Calendar
        let today: Date
        let tomorrow: Date
        let dates: [Date]
        let keys: [String]
        let keyByDate: [Date: String]

        init?(now: Date, count: Int, calendar current: Calendar) {
            // A fixed copy: the autoupdating calendar always equals itself, so it could not tell that the time zone changed.
            var calendar = Calendar(identifier: current.identifier)
            calendar.timeZone = TimeZone(identifier: current.timeZone.identifier) ?? current.timeZone
            let today = calendar.startOfDay(for: now)
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
            let dates = (0..<count).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            self.calendar = calendar
            self.today = today
            self.tomorrow = tomorrow
            self.dates = dates
            keys = dates.map { DayIdentifier.string(for: $0, calendar: calendar) }
            keyByDate = Dictionary(zip(dates, keys)) { first, _ in first }
        }

        func isValid(for now: Date, calendar current: Calendar) -> Bool {
            now >= today && now < tomorrow
                && calendar.identifier == current.identifier && calendar.timeZone.identifier == current.timeZone.identifier
        }
    }

    private func recentDays(now: Date) -> RecentDays? {
        if let recentDaysCache, recentDaysCache.isValid(for: now, calendar: calendar) { return recentDaysCache }
        recentDaysCache = RecentDays(now: now, count: Self.retentionDays, calendar: calendar)
        return recentDaysCache
    }

    /// The habits completed on each of the retained days, newest first, with the days' keys.
    private func recentCompletions(now: Date) -> (keys: [String], completed: [Set<UUID>]) {
        guard let days = recentDays(now: now) else { return ([], []) }
        if let recentCompletionsCache { return (days.keys, recentCompletionsCache) }
        let completed = days.keys.map { records[$0]?.completedHabitIDs ?? [] }
        recentCompletionsCache = completed
        return (days.keys, completed)
    }

    private func key(for date: Date) -> String {
        recentDays(now: Date())?.keyByDate[date] ?? DayIdentifier.string(for: date, calendar: calendar)
    }

    /// Newest first.
    private func recentKeys(count: Int, now: Date) -> ArraySlice<String> {
        if count <= Self.retentionDays, let days = recentDays(now: now) { return days.keys.prefix(count) }
        return datesEndingToday(count: count, now: now).map { DayIdentifier.string(for: $0, calendar: calendar) }[...]
    }

    private func isCompleted(_ habit: HabitDefinition, onDay day: String) -> Bool {
        records[day]?.completedHabitIDs.contains(habit.id) == true
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        currentDay = DayIdentifier.string(for: Date(), calendar: calendar)
        load()
        refreshDay()
        observeCalendarChanges()
    }

    var completedTodayCount: Int {
        habits.reduce(into: 0) { count, habit in
            if isCompletedToday(habit) { count += 1 }
        }
    }

    var todayCompletionRate: Double {
        guard !habits.isEmpty else { return 0 }
        return Double(completedTodayCount) / Double(habits.count)
    }

    func refreshDay(now: Date = Date()) {
        let newDay = DayIdentifier.string(for: now, calendar: calendar)
        if currentDay != newDay {
            currentDay = newDay
        }
        pruneRecords(now: now)
    }

    @discardableResult
    func addHabit(title: String, now: Date = Date()) -> HabitDefinition? {
        let normalizedTitle = Self.normalizedTitle(title)
        guard !normalizedTitle.isEmpty else { return nil }

        refreshDay(now: now)
        let habit = HabitDefinition(
            id: UUID(),
            title: normalizedTitle,
            sortOrder: habits.count,
            creationDay: DayIdentifier.string(for: now, calendar: calendar)
        )
        var updatedHabits = habits
        updatedHabits.append(habit)
        habits = updatedHabits
        persist()
        return habit
    }

    func renameHabit(_ habit: HabitDefinition, title: String) {
        let normalizedTitle = Self.normalizedTitle(title)
        guard !normalizedTitle.isEmpty,
              let index = habits.firstIndex(where: { $0.id == habit.id }) else {
            return
        }

        var updatedHabits = habits
        updatedHabits[index].title = normalizedTitle
        habits = updatedHabits
        persist()
    }

    func deleteHabit(_ habit: HabitDefinition) {
        habits = habits.filter { $0.id != habit.id }
        normalizeSortOrder()

        for day in Array(records.keys) {
            records[day]?.completedHabitIDs.remove(habit.id)
            if records[day]?.completedHabitIDs.isEmpty == true {
                records.removeValue(forKey: day)
            }
        }
        persist()
    }

    func moveHabit(_ habit: HabitDefinition, before target: HabitDefinition) {
        guard habit.id != target.id,
              let sourceIndex = habits.firstIndex(where: { $0.id == habit.id }),
              let targetIndex = habits.firstIndex(where: { $0.id == target.id }) else {
            return
        }

        var updatedHabits = habits
        let moved = updatedHabits.remove(at: sourceIndex)
        let destination = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        updatedHabits.insert(moved, at: destination)
        habits = updatedHabits
        normalizeSortOrder()
        persist()
    }

    func isCompletedToday(_ habit: HabitDefinition) -> Bool {
        records[currentDay]?.completedHabitIDs.contains(habit.id) == true
    }

    func dayState(for habit: HabitDefinition, on date: Date) -> HabitDayState {
        let day = key(for: date)
        guard day >= habit.creationDay, day <= currentDay else { return .ineligible }
        return isCompleted(habit, onDay: day) ? .complete : .incomplete
    }

    func toggle(_ habit: HabitDefinition, on date: Date, now: Date = Date()) {
        refreshDay(now: now)
        let day = DayIdentifier.string(for: date, calendar: calendar)
        guard day <= currentDay,
              let habitIndex = habits.firstIndex(where: { $0.id == habit.id }) else {
            return
        }

        // Marking a day before the habit existed backfills it, so the habit starts on that day.
        if day < habits[habitIndex].creationDay {
            var updatedHabits = habits
            updatedHabits[habitIndex].creationDay = day
            habits = updatedHabits
        }

        var record = records[day] ?? HabitDayRecord(day: day, completedHabitIDs: [])
        if record.completedHabitIDs.contains(habit.id) {
            record.completedHabitIDs.remove(habit.id)
        } else {
            record.completedHabitIDs.insert(habit.id)
        }

        if record.completedHabitIDs.isEmpty {
            records.removeValue(forKey: day)
        } else {
            records[day] = record
        }
        persist()
    }

    func aggregateCompletionSummary(days: Int, now: Date = Date()) -> HabitCompletionSummary {
        guard days > 0 else {
            return HabitCompletionSummary(completedCount: 0, eligibleCount: 0)
        }
        var completed = 0
        var eligible = 0

        for day in recentKeys(count: days, now: now) {
            let counts = completionCounts(onDay: day)
            completed += counts.completed
            eligible += counts.eligible
        }

        return HabitCompletionSummary(completedCount: completed, eligibleCount: eligible)
    }

    func statistics(for habit: HabitDefinition, now: Date = Date()) -> HabitStatistics {
        HabitStatistics(
            currentStreak: currentStreak(for: habit, now: now),
            bestStreak: bestStreak(for: habit, now: now),
            thirtyDayRate: completionRate(for: habit, days: 30, now: now)
        )
    }

    func daySummary(for date: Date, now: Date = Date()) -> HabitDaySummary {
        let days = recentDays(now: now)
        let day = days?.keyByDate[date] ?? DayIdentifier.string(for: date, calendar: calendar)
        guard day <= days?.keys.first ?? DayIdentifier.string(for: now, calendar: calendar) else {
            return HabitDaySummary(
                day: day,
                date: date,
                completedCount: 0,
                eligibleCount: 0
            )
        }

        let counts = completionCounts(onDay: day)
        return HabitDaySummary(
            day: day,
            date: date,
            completedCount: counts.completed,
            eligibleCount: counts.eligible
        )
    }

    private func completionCounts(onDay day: String) -> (completed: Int, eligible: Int) {
        let completedIDs = records[day]?.completedHabitIDs ?? []
        var completed = 0
        var eligible = 0
        for habit in habits where habit.creationDay <= day {
            eligible += 1
            if completedIDs.contains(habit.id) { completed += 1 }
        }
        return (completed, eligible)
    }

    static func normalizedTitle(_ title: String) -> String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }

    private func completionRate(for habit: HabitDefinition, days: Int, now: Date) -> Double {
        let eligibleDays = recentKeys(count: days, now: now).filter { $0 >= habit.creationDay }
        guard !eligibleDays.isEmpty else { return 0 }

        let completed = eligibleDays.count { isCompleted(habit, onDay: $0) }
        return Double(completed) / Double(eligibleDays.count)
    }

    func currentStreak(for habit: HabitDefinition, now: Date = Date()) -> Int {
        // Records older than the retained days are pruned, so no streak reaches past them.
        let days = recentCompletions(now: now)
        var streak = 0
        for (index, day) in days.keys.enumerated() {
            guard day >= habit.creationDay else { break }
            if days.completed[index].contains(habit.id) {
                streak += 1
            } else if index > 0 {
                // Today does not break the streak until it is over.
                break
            }
        }
        return streak
    }

    private func bestStreak(for habit: HabitDefinition, now: Date) -> Int {
        let days = recentCompletions(now: now)
        var best = 0
        var current = 0

        for (index, day) in days.keys.enumerated() {
            guard day >= habit.creationDay else { break }

            if days.completed[index].contains(habit.id) {
                current += 1
                best = max(best, current)
            } else {
                current = 0
            }
        }
        return best
    }

    /// Newest first.
    func datesEndingToday(count: Int, now: Date = Date()) -> [Date] {
        guard count > 0 else { return [] }
        if count <= Self.retentionDays, let days = recentDays(now: now) { return Array(days.dates.prefix(count)) }
        let today = calendar.startOfDay(for: now)
        return (0..<count).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today)
        }
    }

    private func normalizeSortOrder() {
        for index in habits.indices {
            habits[index].sortOrder = index
        }
    }

    private func pruneRecords(now: Date) {
        guard let cutoffDate = calendar.date(
            byAdding: .day,
            value: -(Self.retentionDays - 1),
            to: calendar.startOfDay(for: now)
        ) else {
            return
        }
        let cutoff = DayIdentifier.string(for: cutoffDate, calendar: calendar)
        let kept = records.filter { $0.key >= cutoff }
        guard kept.count != records.count else { return }
        records = kept
        persist()
    }

    private func load() {
        guard let data = defaults.data(forKey: BangBarSettings.Key.habitsData),
              let stored = try? JSONDecoder().decode(StoredData.self, from: data),
              stored.version == Self.storageVersion else {
            habits = []
            records = [:]
            return
        }

        habits = stored.habits.sorted { $0.sortOrder < $1.sortOrder }
        normalizeSortOrder()
        records = Dictionary(uniqueKeysWithValues: stored.records.map { ($0.day, $0) })
    }

    private func persist() {
        let stored = StoredData(
            version: Self.storageVersion,
            habits: habits,
            records: records.values.sorted { $0.day < $1.day }
        )
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: BangBarSettings.Key.habitsData)
    }

    private func observeCalendarChanges() {
        DayIdentifier.changes
            .sink { [weak self] in self?.refreshDay() }
            .store(in: &cancellables)
    }
}
