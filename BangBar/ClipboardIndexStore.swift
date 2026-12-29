import Foundation

/// Keeps the clipboard index and its groups on disk, the index as a snapshot plus a journal of
/// the changes since, so that copying a line does not rewrite every text in the history. Not thread-safe: the service calls it on its persistence queue.
nonisolated final class ClipboardIndexStore: @unchecked Sendable {
    /// One journal line. Replaying a line that the snapshot already contains changes nothing.
    private struct Change: Codable {
        var removed: [UUID] = []
        /// New items, newest first, and changed ones.
        var put: [ClipboardHistoryItem] = []
    }

    /// The journal is folded into the snapshot once it outgrows this or the snapshot itself.
    private static let minimumJournalLimit = 256 * 1_024

    private let snapshotURL: URL
    private let journalURL: URL
    private let groupsURL: URL
    /// What the files hold; nil until the first save, which always writes a snapshot.
    private var savedItems: [ClipboardHistoryItem]?
    private var savedGroups: [ClipboardImageGroup]?
    private var snapshotSize = 0
    private var journalSize = 0

    init(directory: URL) {
        snapshotURL = directory.appendingPathComponent("index.json")
        journalURL = directory.appendingPathComponent("index-journal.jsonl")
        groupsURL = directory.appendingPathComponent("groups.json")
    }

    /// nil when there is no readable snapshot.
    func load() -> [ClipboardHistoryItem]? {
        guard let data = try? Data(contentsOf: snapshotURL),
              var items = try? JSONDecoder().decode([ClipboardHistoryItem].self, from: data) else { return nil }
        for line in (try? Data(contentsOf: journalURL))?.split(separator: UInt8(ascii: "\n")) ?? [] {
            // A crash can cut the last line short.
            guard let change = try? JSONDecoder().decode(Change.self, from: line) else { break }
            items = Self.applying(change, to: items)
        }
        return items
    }

    /// `rewriting` leaves nothing of removed items on disk; otherwise they can stay in the files for a while.
    func save(_ items: [ClipboardHistoryItem], rewriting: Bool) throws {
        if journalSize == 0, items == savedItems { return }
        if !rewriting, let savedItems {
            if items == savedItems { return }
            let change = Self.change(from: savedItems, to: items)
            if Self.applying(change, to: savedItems) == items,
               journalSize < max(Self.minimumJournalLimit, snapshotSize) {
                try append(change)
                self.savedItems = items
                return
            }
        }
        let data = try JSONEncoder().encode(items)
        try data.write(to: snapshotURL, options: .atomic)
        // Not `try?`: a journal left behind would bring removed items back.
        if FileManager.default.fileExists(atPath: journalURL.path) {
            try FileManager.default.removeItem(at: journalURL)
        }
        snapshotSize = data.count
        journalSize = 0
        savedItems = items
    }

    func loadGroups() -> [ClipboardImageGroup] {
        (try? JSONDecoder().decode([ClipboardImageGroup].self, from: Data(contentsOf: groupsURL))) ?? []
    }

    func save(_ groups: [ClipboardImageGroup]) throws {
        guard groups != savedGroups else { return }
        try JSONEncoder().encode(groups).write(to: groupsURL, options: .atomic)
        savedGroups = groups
    }

    private func append(_ change: Change) throws {
        // Until this succeeds the journal's end is unknown, so a failure makes the next save write a snapshot.
        savedItems = nil
        let line = try JSONEncoder().encode(change) + [UInt8(ascii: "\n")]
        if journalSize == 0 {
            try line.write(to: journalURL)
        } else {
            let file = try FileHandle(forWritingTo: journalURL)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: line)
        }
        journalSize += line.count
    }

    private static func change(from old: [ClipboardHistoryItem], to new: [ClipboardHistoryItem]) -> Change {
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newIDs = Set(new.map(\.id))
        return Change(
            removed: old.map(\.id).filter { !newIDs.contains($0) },
            put: new.filter { oldByID[$0.id] != $0 }
        )
    }

    private static func applying(_ change: Change, to items: [ClipboardHistoryItem]) -> [ClipboardHistoryItem] {
        let removed = Set(change.removed)
        var put = Dictionary(change.put.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = items.filter { !removed.contains($0.id) }.map { put.removeValue(forKey: $0.id) ?? $0 }
        return change.put.filter { put[$0.id] != nil } + kept
    }
}
