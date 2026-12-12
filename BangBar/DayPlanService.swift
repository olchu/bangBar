import Combine
import Foundation
import SwiftUI

struct DayPlanItem: Codable, Hashable, Identifiable {
    let id: UUID
    var title: String
    var date: String
    var isCompleted: Bool = false
    var groupID: UUID? = nil
}

struct DayPlanGroup: Codable, Hashable, Identifiable {
    let id: UUID
    var name: String
    var colorHex: String
}

@MainActor
final class DayPlanService: ObservableObject {
    static let shared = DayPlanService()
    static let maximumGroupCount = 5

    @Published private(set) var items: [DayPlanItem] = []
    @Published private(set) var groups: [DayPlanGroup] = []
    @Published private(set) var currentDay = ""

    private struct StoredData: Codable {
        var version: Int
        var items: [DayPlanItem]
        var groups: [DayPlanGroup]?
    }

    private struct LegacyDayPlanItem: Codable {
        let id: UUID
        var title: String
        var date: String
        var isCompleted: Bool
    }

    private struct LegacyStoredData: Codable {
        var version: Int
        var items: [LegacyDayPlanItem]
    }

    private static let storageVersion = 2

    private let storageURL: URL
    private let calendar: Calendar
    private let now: () -> Date
    private var cancellables: Set<AnyCancellable> = []
    private var externalStorageCancellable: AnyCancellable?
    private var externalStorageMonitoringClients = 0
    private var lastKnownStorageModificationDate: Date?
    private var lastBackedUpModificationDate: Date?

    init(
        storageURL: URL = DayPlanService.resolveStorageURL(),
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping () -> Date = Date.init
    ) {
        self.storageURL = storageURL
        self.calendar = calendar
        self.now = now
        currentDay = DayIdentifier.string(for: now(), calendar: calendar)
        reload()
        observeCalendarChanges()
    }

    var todaysItems: [DayPlanItem] {
        items.filter { $0.date == currentDay }
    }

    func refreshDay() {
        let newDay = DayIdentifier.string(for: now(), calendar: calendar)
        guard currentDay != newDay else { return }
        currentDay = newDay
        mutate { rolloverIncompletePlans(to: newDay) }
    }

    func togglePlanCompletion(_ plan: DayPlanItem) {
        mutate {
            guard let index = items.firstIndex(where: { $0.id == plan.id }) else { return false }
            items[index].isCompleted.toggle()
            return true
        }
    }

    /// Every change first picks up what another Mac or app copy saved, so saving here never overwrites it.
    private func mutate(_ change: () -> Bool) {
        syncFromStorageIfChanged()
        if change() {
            persist()
        }
    }

    private func rolloverIncompletePlans(to day: String) -> Bool {
        var didChange = false
        for index in items.indices where !items[index].isCompleted && items[index].date < day {
            items[index].date = day
            didChange = true
        }
        return didChange
    }

    /// A file that is missing or unreadable never clears the plans in memory: iCloud can evict the file
    /// or hand it over mid-sync, and wiping the list there made the next save erase every plan for good.
    func reload() {
        guard let modificationDate = storageModificationDate() else {
            lastKnownStorageModificationDate = nil
            return
        }

        // A failed read leaves the last known date alone, so the next sync or save reads the file again.
        guard let data = readStorage(), let stored = Self.decodeStoredData(data) else {
            if lastBackedUpModificationDate != modificationDate {
                backUpUnreadableFile(modifiedAt: modificationDate)
            }
            return
        }
        lastKnownStorageModificationDate = modificationDate

        groups = stored.groups ?? []
        items = stored.items.map { item in
            var migratedItem = item
            migratedItem.groupID = validGroupID(item.groupID, in: groups)
            return migratedItem
        }
        let didRollOver = rolloverIncompletePlans(to: currentDay)
        if didRollOver || stored.version != Self.storageVersion {
            persist()
        }
    }

    private static func decodeStoredData(_ data: Data) -> StoredData? {
        let decoder = JSONDecoder()
        if let stored = try? decoder.decode(StoredData.self, from: data),
           stored.version == storageVersion {
            return stored
        }
        guard let legacy = try? decoder.decode(LegacyStoredData.self, from: data),
              legacy.version == 1 else {
            return nil
        }
        let items = legacy.items.map {
            DayPlanItem(id: $0.id, title: $0.title, date: $0.date, isCompleted: $0.isCompleted, groupID: nil)
        }
        return StoredData(version: 1, items: items, groups: [])
    }

    func syncFromStorageIfChanged() {
        let modificationDate = storageModificationDate()
        guard modificationDate != lastKnownStorageModificationDate else { return }
        reload()
    }

    func beginExternalStorageMonitoring() {
        externalStorageMonitoringClients += 1
        guard externalStorageMonitoringClients == 1 else { return }

        syncFromStorageIfChanged()
        externalStorageCancellable = Timer.publish(every: 8, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.syncFromStorageIfChanged()
            }
    }

    func endExternalStorageMonitoring() {
        externalStorageMonitoringClients = max(externalStorageMonitoringClients - 1, 0)
        guard externalStorageMonitoringClients == 0 else { return }
        externalStorageCancellable?.cancel()
        externalStorageCancellable = nil
    }

    @discardableResult
    func addPlan(title: String, date: Date, groupID: UUID? = nil) -> DayPlanItem? {
        refreshDay()
        let normalizedTitle = Self.normalizedTitle(title)
        guard !normalizedTitle.isEmpty else { return nil }

        var plan: DayPlanItem?
        mutate {
            let newPlan = DayPlanItem(
                id: UUID(),
                title: normalizedTitle,
                date: DayIdentifier.string(for: date, calendar: calendar),
                groupID: validGroupID(groupID)
            )
            items.append(newPlan)
            plan = newPlan
            return true
        }
        return plan
    }

    func updatePlan(_ plan: DayPlanItem, title: String, date: Date, groupID: UUID? = nil) {
        let normalizedTitle = Self.normalizedTitle(title)
        guard !normalizedTitle.isEmpty else { return }

        mutate {
            guard let index = items.firstIndex(where: { $0.id == plan.id }) else { return false }
            items[index].title = normalizedTitle
            items[index].date = DayIdentifier.string(for: date, calendar: calendar)
            items[index].groupID = validGroupID(groupID)
            return true
        }
    }

    func group(for plan: DayPlanItem) -> DayPlanGroup? {
        guard let groupID = plan.groupID else { return nil }
        return groups.first { $0.id == groupID }
    }

    @discardableResult
    func addGroup(name: String, colorHex: String) -> DayPlanGroup? {
        let normalizedName = Self.normalizedGroupName(name)
        guard !normalizedName.isEmpty else { return nil }

        var group: DayPlanGroup?
        mutate {
            guard groups.count < Self.maximumGroupCount else { return false }
            let newGroup = DayPlanGroup(
                id: UUID(),
                name: normalizedName,
                colorHex: Self.normalizedColorHex(colorHex)
            )
            groups.append(newGroup)
            group = newGroup
            return true
        }
        return group
    }

    func updateGroup(_ group: DayPlanGroup, name: String, colorHex: String) {
        let normalizedName = Self.normalizedGroupName(name)
        guard !normalizedName.isEmpty else { return }

        mutate {
            guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return false }
            groups[index].name = normalizedName
            groups[index].colorHex = Self.normalizedColorHex(colorHex)
            return true
        }
    }

    func deleteGroup(_ group: DayPlanGroup) {
        mutate {
            groups.removeAll { $0.id == group.id }
            for index in items.indices where items[index].groupID == group.id {
                items[index].groupID = nil
            }
            return true
        }
    }

    func deletePlan(_ plan: DayPlanItem) {
        mutate {
            items.removeAll { $0.id == plan.id }
            return true
        }
    }

    func movePlans(_ orderedPlans: [DayPlanItem], from source: IndexSet, to destination: Int) {
        var reorderedPlans = orderedPlans
        reorderedPlans.move(fromOffsets: source, toOffset: destination)
        let reorderedIDs = reorderedPlans.map(\.id)
        let affectedIDs = Set(orderedPlans.map(\.id))

        mutate {
            let movedItems = reorderedIDs.compactMap { id in
                items.first { $0.id == id }
            }
            guard movedItems.count == reorderedPlans.count else { return false }

            var movedIterator = movedItems.makeIterator()
            items = items.map { item in
                affectedIDs.contains(item.id) ? (movedIterator.next() ?? item) : item
            }
            return true
        }
    }

    static func normalizedTitle(_ title: String) -> String {
        String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
    }

    private static func normalizedGroupName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
    }

    private static func normalizedColorHex(_ colorHex: String) -> String {
        let trimmed = colorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "#FF3B30" : trimmed
    }

    private func validGroupID(_ groupID: UUID?) -> UUID? {
        validGroupID(groupID, in: groups)
    }

    private func validGroupID(_ groupID: UUID?, in groups: [DayPlanGroup]) -> UUID? {
        guard let groupID, groups.contains(where: { $0.id == groupID }) else { return nil }
        return groupID
    }

    private func persist() {
        let stored = StoredData(version: Self.storageVersion, items: items, groups: groups)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        NSFileCoordinator().coordinate(writingItemAt: storageURL, options: .forReplacing, error: nil) { url in
            try? data.write(to: url, options: .atomic)
        }
        lastKnownStorageModificationDate = storageModificationDate()
    }

    /// Coordinated so iCloud finishes downloading or replacing the file before it is read.
    private func readStorage() -> Data? {
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: storageURL, options: [], error: nil) { url in
            data = try? Data(contentsOf: url)
        }
        return data
    }

    private func storageModificationDate() -> Date? {
        try? FileManager.default
            .attributesOfItem(atPath: storageURL.path)[.modificationDate] as? Date
    }

    private func backUpUnreadableFile(modifiedAt modificationDate: Date) {
        lastBackedUpModificationDate = modificationDate
        let salvageURL = storageURL.deletingPathExtension()
            .appendingPathExtension("corrupt-\(Int(now().timeIntervalSince1970)).json")
        try? FileManager.default.copyItem(at: storageURL, to: salvageURL)
    }

    nonisolated static func resolveStorageURL() -> URL {
        let fm = FileManager.default
        let iCloudDriveRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

        let baseDirectory: URL
        if fm.fileExists(atPath: iCloudDriveRoot.path) {
            baseDirectory = iCloudDriveRoot.appendingPathComponent("BangBar/DayPlans", isDirectory: true)
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            baseDirectory = appSupport.appendingPathComponent("BangBar/DayPlans", isDirectory: true)
        }

        return baseDirectory.appendingPathComponent("plans.json")
    }

    private func observeCalendarChanges() {
        DayIdentifier.changes
            .sink { [weak self] in self?.refreshDay() }
            .store(in: &cancellables)
    }

}
