import AppKit
import Combine
import Foundation

nonisolated struct ShelfFile: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var bookmark: Data
    var name: String
}

/// Files kept at the notch. Holds bookmarks to the originals rather than copies, so a renamed or moved file is still found.
@MainActor
final class FileShelfService: ObservableObject {
    static let maximumFileCount = 50

    @Published private(set) var files: [ShelfFile] = []

    private let storageURL: URL
    /// Where dropped images and web links are written; these copies belong to the shelf and leave with their card.
    let importsDirectory: URL
    /// Images and links dropped on AirDrop or Convert never join the shelf, so their copies go where the system cleans up.
    nonisolated static let transientImportsDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("BangBar Drops", isDirectory: true)
    private let writeQueue = DispatchQueue(label: "BangBar.FileShelf.write", qos: .utility)
    private var resolvedURLs: [UUID: URL] = [:]

    init(storageURL: URL = FileShelfService.defaultStorageURL()) {
        self.storageURL = storageURL
        importsDirectory = storageURL.deletingLastPathComponent().appendingPathComponent("Imports", isDirectory: true)
        load()
    }

    func url(for file: ShelfFile) -> URL? {
        if let url = resolvedURLs[file.id] { return url }
        let url = Self.resolve(file.bookmark)?.url
        resolvedURLs[file.id] = url
        return url
    }

    /// Adds files to the front. A file already on the shelf moves to the front instead of appearing twice.
    func add(_ urls: [URL]) {
        var addedPaths = Set<String>()
        let fileURLs = urls.filter(\.isFileURL).map(\.standardizedFileURL).filter { addedPaths.insert($0.path).inserted }
        guard !fileURLs.isEmpty else { return }

        let replaced = Set(files.filter { addedPaths.contains(url(for: $0)?.standardizedFileURL.path ?? "") }.map(\.id))
        files.removeAll { replaced.contains($0.id) }
        replaced.forEach { resolvedURLs[$0] = nil }

        let newFiles = fileURLs.compactMap { url -> ShelfFile? in
            guard let bookmark = try? url.bookmarkData() else { return nil }
            let file = ShelfFile(id: UUID(), bookmark: bookmark, name: url.lastPathComponent)
            resolvedURLs[file.id] = url
            return file
        }
        files.insert(contentsOf: newFiles, at: 0)
        if files.count > Self.maximumFileCount {
            let dropped = Array(files[Self.maximumFileCount...])
            files.removeLast(files.count - Self.maximumFileCount)
            discard(dropped)
        }
        persist()
    }

    func remove(_ file: ShelfFile) {
        files.removeAll { $0.id == file.id }
        discard([file])
        persist()
    }

    func clear() {
        let dropped = files
        files.removeAll()
        discard(dropped)
        persist()
    }

    /// Drops files that no longer resolve and refreshes names and bookmarks of moved or renamed ones. The files are
    /// looked up off the main thread, so one on a slow disk does not hold the panel.
    func pruneMissingFiles() async {
        let checked = files
        let current = await Task.detached(priority: .userInitiated) { checked.map(Self.locate) }.value
        let results = Dictionary(uniqueKeysWithValues: zip(checked, current))
        let pruned = files.compactMap { file -> ShelfFile? in
            // Added or changed while the lookup ran.
            guard let result = results[file] else { return file }
            resolvedURLs[file.id] = result?.url
            return result?.file
        }
        guard pruned != files else { return }
        files = pruned
        persist()
    }

    private nonisolated static func locate(_ file: ShelfFile) -> (file: ShelfFile, url: URL)? {
        guard let (url, isStale) = resolve(file.bookmark),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        var updated = file
        if isStale, let bookmark = try? url.bookmarkData() {
            updated.bookmark = bookmark
        }
        updated.name = url.lastPathComponent
        return (updated, url)
    }

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func copy(_ url: URL) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    static func sendWithAirDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        // The AirDrop picker belongs to the app that asks for it; an accessory app has to come forward first.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    func sendAllWithAirDrop() {
        Self.sendWithAirDrop(files.compactMap(url(for:)))
    }

    /// Never mounts a volume or shows UI: a file on an unplugged drive must not stall the panel.
    private nonisolated static func resolve(_ bookmark: Data) -> (url: URL, isStale: Bool)? {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI, .withoutMounting],
            bookmarkDataIsStale: &isStale
        ) else { return nil }
        return (url, isStale)
    }

    /// Deletes the shelf's own copies of dropped images and links; files the user dropped are never touched.
    private func discard(_ dropped: [ShelfFile]) {
        let importsPath = importsDirectory.standardizedFileURL.path + "/"
        for file in dropped {
            if let url = url(for: file), url.standardizedFileURL.path.hasPrefix(importsPath) {
                try? FileManager.default.removeItem(at: url)
            }
            resolvedURLs[file.id] = nil
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let stored = try? JSONDecoder().decode([ShelfFile].self, from: data) else { return }
        files = stored
    }

    private func persist() {
        let snapshot = files
        let storageURL = storageURL
        writeQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    nonisolated static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("BangBar/FileShelf/shelf.json")
    }
}
