import Combine
import Foundation
import SwiftUI

struct DayPlanItem: Codable, Hashable, Identifiable {
    let id: UUID
    var title: String
    var date: String
    var isCompleted: Bool = false
    var groupID: UUID? = nil
    /// The user's last change, which decides between copies saved on two Macs. Moving to the next day does not count.
    var modifiedAt: Date? = nil
}

struct DeletedDayPlan: Codable, Hashable {
    let id: UUID
    let deletedAt: Date
}

/// Everything in the plans file.
struct DayPlanData: Codable, Equatable {
    var version: Int
    var items: [DayPlanItem]
    var groups: [DayPlanGroup]?
    /// Missing in files saved by app versions that did not record deletions.
    var deleted: [DeletedDayPlan]?

    /// Takes the latest change of each plan from another copy of the file. The order and groups stay as here.
    func merging(_ other: DayPlanData) -> DayPlanData {
        var deletions: [UUID: Date] = [:]
        for deletion in (deleted ?? []) + (other.deleted ?? []) {
            deletions[deletion.id] = max(deletions[deletion.id] ?? .distantPast, deletion.deletedAt)
        }
        let otherItems = Dictionary(other.items.map { ($0.id, $0) }) { first, _ in first }
        let ids = Set(items.map(\.id))
        // A plan without a date of change may just be missing here because it was deleted before deletions were recorded.
        let added = deleted == nil ? [] : other.items.filter { !ids.contains($0.id) && $0.modifiedAt != nil }

        var result = self
        result.items = (items.map { item in otherItems[item.id].map { Self.latest(item, $0) } ?? item } + added)
            .filter { item in deletions[item.id].map { $0 < item.modifiedAt ?? .distantPast } ?? true }
        let groupIDs = Set((groups ?? []).map(\.id))
        let usedGroupIDs = Set(result.items.compactMap(\.groupID))
        result.groups = (groups ?? []) + (other.groups ?? []).filter { !groupIDs.contains($0.id) && usedGroupIDs.contains($0.id) }
        if deleted != nil || other.deleted != nil {
            result.deleted = deletions.map { DeletedDayPlan(id: $0.key, deletedAt: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString }
        }
        return result
    }

    private static func latest(_ first: DayPlanItem, _ second: DayPlanItem) -> DayPlanItem {
        if let firstDate = first.modifiedAt, let secondDate = second.modifiedAt {
            return secondDate > firstDate ? second : first
        }
        // Saved by an older app version, so there is no telling which is newer: a completed plan must not come back.
        var item = first.modifiedAt == nil && second.modifiedAt != nil ? second : first
        if !item.isCompleted, let completed = [first, second].first(where: \.isCompleted) {
            item.isCompleted = true
            item.date = completed.date
        }
        return item
    }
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
    private static let deletionRetention: TimeInterval = 180 * 24 * 3600

    private let storageURL: URL
    private let calendar: Calendar
    private let now: () -> Date
    private var deleted: [DeletedDayPlan] = []
    private var isCheckingConflicts = false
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
        mergeConflictingVersions()
        observeCalendarChanges()
    }

    var todaysItems: [DayPlanItem] {
        items.filter { $0.date == currentDay }
    }

    func refreshDay() {
        let newDay = DayIdentifier.string(for: now(), calendar: calendar)
        guard currentDay != newDay else { return }
        currentDay = newDay
        syncFromStorageIfChanged()
        rolloverIncompletePlans()
    }

    func togglePlanCompletion(_ plan: DayPlanItem) {
        mutate {
            guard let index = items.firstIndex(where: { $0.id == plan.id }) else { return false }
            items[index].isCompleted.toggle()
            items[index].modifiedAt = now()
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

    /// Never saved by itself: every Mac works it out alone. Saving it at midnight made two Macs write at once, and the
    /// copy that won in iCloud could bring back plans completed on the other.
    private func rolloverIncompletePlans() {
        let rolledOver = Self.rolledOver(items, to: currentDay)
        if rolledOver != items { items = rolledOver }
    }

    private static func rolledOver(_ items: [DayPlanItem], to day: String) -> [DayPlanItem] {
        items.map { item in
            guard !item.isCompleted, item.date < day else { return item }
            var item = item
            item.date = day
            return item
        }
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

        // Another Mac may have saved an older copy over a change made here.
        let merged = items.isEmpty && deleted.isEmpty ? stored : stored.merging(currentData)
        // An older app version leaves out the list of deletions; an empty one is no reason to save the file again.
        var comparable = stored
        comparable.groups = stored.groups ?? []
        if merged.deleted == [] { comparable.deleted = [] }
        let needsSaving = !(items.isEmpty && deleted.isEmpty) && merged != comparable
        apply(merged)
        if needsSaving || stored.version != Self.storageVersion {
            persist()
        }
    }

    private var currentData: DayPlanData {
        DayPlanData(version: Self.storageVersion, items: items, groups: groups, deleted: deleted)
    }

    private func apply(_ data: DayPlanData) {
        let newGroups = data.groups ?? []
        let newItems = Self.rolledOver(data.items, to: currentDay).map { item in
            var item = item
            item.groupID = validGroupID(item.groupID, in: newGroups)
            return item
        }
        if groups != newGroups { groups = newGroups }
        if items != newItems { items = newItems }
        deleted = data.deleted ?? []
    }

    /// Read in the background, then used only on the main thread.
    private struct ConflictingVersion: @unchecked Sendable {
        let version: NSFileVersion
        let data: Data
    }

    /// Two Macs saving at about the same time leave iCloud with one file and the other copy as a conflicting version.
    private func mergeConflictingVersions() {
        guard !isCheckingConflicts else { return }
        isCheckingConflicts = true
        let storageURL = storageURL
        Task { [weak self] in
            let versions = await Task.detached(priority: .utility) {
                (NSFileVersion.unresolvedConflictVersionsOfItem(at: storageURL) ?? [])
                    .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
                    .compactMap { version in (try? Data(contentsOf: version.url)).map { ConflictingVersion(version: version, data: $0) } }
            }.value
            guard let self else { return }
            self.isCheckingConflicts = false
            let readable = versions.compactMap { conflict in Self.decodeStoredData(conflict.data).map { (conflict.version, $0) } }
            guard !readable.isEmpty, self.lastKnownStorageModificationDate != nil else { return }
            self.syncFromStorage()
            let merged = readable.reduce(self.currentData) { $0.merging($1.1) }
            if merged != self.currentData {
                self.apply(merged)
                guard self.persist() else { return }
            }
            readable.forEach { $0.0.isResolved = true }
        }
    }

    private static func decodeStoredData(_ data: Data) -> DayPlanData? {
        let decoder = JSONDecoder()
        if let stored = try? decoder.decode(DayPlanData.self, from: data),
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
        return DayPlanData(version: 1, items: items, groups: [])
    }

    func syncFromStorageIfChanged() {
        syncFromStorage()
        mergeConflictingVersions()
    }

    private func syncFromStorage() {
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
                groupID: validGroupID(groupID),
                modifiedAt: now()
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
            items[index].modifiedAt = now()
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
                items[index].modifiedAt = now()
            }
            return true
        }
    }

    func deletePlan(_ plan: DayPlanItem) {
        mutate {
            items.removeAll { $0.id == plan.id }
            deleted.removeAll { $0.id == plan.id || now().timeIntervalSince($0.deletedAt) > Self.deletionRetention }
            deleted.append(DeletedDayPlan(id: plan.id, deletedAt: now()))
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

    @discardableResult
    private func persist() -> Bool {
        guard let data = try? JSONEncoder().encode(currentData) else { return false }
        try? FileManager.default.createDirectory(
            at: storageURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var isSaved = false
        NSFileCoordinator().coordinate(writingItemAt: storageURL, options: .forReplacing, error: nil) { url in
            isSaved = (try? data.write(to: url, options: .atomic)) != nil
        }
        lastKnownStorageModificationDate = storageModificationDate()
        return isSaved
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
