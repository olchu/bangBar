import Foundation

@main
struct ClipboardIndexStoreTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = directory.appendingPathComponent("index.json")
        let journal = directory.appendingPathComponent("index-journal.jsonl")
        func reloaded() -> [ClipboardHistoryItem]? { ClipboardIndexStore(directory: directory).load() }

        expect(reloaded() == nil, "no snapshot reads as nil, not as an empty history")

        let store = ClipboardIndexStore(directory: directory)
        var items = (0..<50).map { item("text \($0) " + String(repeating: "x", count: 4_000)) }
        try store.save(items, rewriting: false)
        expect(reloaded() == items, "the first save writes a snapshot")
        let snapshotData = try Data(contentsOf: snapshot)

        items.insert(item("copied\nline \u{2028} \"quoted\""), at: 0)
        try store.save(items, rewriting: false)
        expect(reloaded() == items, "a copy survives a reload")
        expect(try Data(contentsOf: snapshot) == snapshotData, "a copy leaves the snapshot alone")
        expect(size(journal) < 1_000, "a copy writes only itself")

        items.removeLast()
        items.insert(contentsOf: [item("b"), item("a")], at: 0)
        items[5].isPinned.toggle()
        try store.save(items, rewriting: false)
        expect(reloaded() == items, "copies, an eviction and a pin in one save")

        let journalSize = size(journal)
        try store.save(items, rewriting: false)
        expect(size(journal) == journalSize, "an unchanged history writes nothing")
        print("PASS: journal")

        try JSONEncoder().encode(items).write(to: snapshot)
        expect(reloaded() == items, "a journal already folded into the snapshot changes nothing")
        var cut = try Data(contentsOf: journal)
        cut.append(Data(#"{"removed":["#.utf8))
        try cut.write(to: journal)
        expect(reloaded() == items, "a line cut short is ignored")
        print("PASS: crashes")

        let secret = items.remove(at: 0)
        try store.save(items, rewriting: true)
        expect(reloaded() == items, "a removal survives a reload")
        expect(!FileManager.default.fileExists(atPath: journal.path), "a removal drops the journal")
        expect(!String(decoding: try Data(contentsOf: snapshot), as: UTF8.self).contains(secret.id.uuidString), "a removed item is gone")

        items.swapAt(3, 9)
        try store.save(items, rewriting: false)
        expect(reloaded() == items, "a reordering the journal cannot express")
        print("PASS: rewrites")

        for index in 0..<200 {
            items.insert(item("\(index) " + String(repeating: "y", count: 4_000)), at: 0)
            try store.save(items, rewriting: false)
            expect(size(journal) < 1_200_000, "the journal stays bounded")
        }
        expect(reloaded() == items, "a long run of copies")

        let next = ClipboardIndexStore(directory: directory)
        _ = next.load()
        try next.save(items, rewriting: false)
        expect(!FileManager.default.fileExists(atPath: journal.path), "the first save after a launch folds the journal in")
        expect(reloaded() == items, "folding keeps every item")
        print("PASS: folding")

        let groups = [ClipboardImageGroup(id: UUID(), name: "Group", createdAt: Date(), isPinned: true)]
        try next.save(groups)
        expect(ClipboardIndexStore(directory: directory).loadGroups() == groups, "groups")
        print("PASS: groups")
    }

    private static func item(_ text: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(id: UUID(), kind: .text, payload: text, contentHash: text, byteCount: text.utf8.count, createdAt: Date(), groupID: nil)
    }

    private static func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) {
        guard (try? condition()) == true else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
