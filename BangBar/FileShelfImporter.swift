import AppKit
import UniformTypeIdentifiers

/// Turns dropped items into files for the shelf: real files as they are, images and web links (dragged from a browser)
/// as files written to the shelf's own import folder. Adapted from DropShelf's `PasteboardImporter`, without downloading.
nonisolated enum FileShelfImporter {
    /// What a drop may hold, and the same kinds on the drag pasteboard, which decide whether a drag opens the shelf.
    /// Keep the two in step. Text selections and window drags have none of them.
    static let acceptedTypes: [UTType] = [.fileURL, .image, .url]
    static let draggedTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .URL]

    /// Returns false when no provider holds anything the shelf can keep.
    static func importFiles(
        from providers: [NSItemProvider],
        into directory: URL,
        completion: @escaping @MainActor ([URL]) -> Void
    ) -> Bool {
        let accepted = providers.filter { provider in
            acceptedTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        }
        guard !accepted.isEmpty else { return false }

        let collector = FileURLCollector(count: accepted.count, completion: completion)
        for (index, provider) in accepted.enumerated() {
            importFile(from: provider, into: directory) { collector.set($0, at: index) }
        }
        return true
    }

    private static func importFile(from provider: NSItemProvider, into directory: URL, completion: @escaping (URL?) -> Void) {
        let isImageWithoutFile = !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            && provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        if isImageWithoutFile {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                completion(data.flatMap { saveImage($0, into: directory) })
            }
            return
        }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            switch url?.scheme {
            case "file": completion(url)
            case "http", "https": completion(url.flatMap { saveWebLocation($0, into: directory) })
            default: completion(nil)
            }
        }
    }

    private static func saveImage(_ data: Data, into directory: URL) -> URL? {
        guard let png = PNGEncoding.isPNG(data) ? data : PNGEncoding.pngData(from: data) else { return nil }
        return write(png, named: "Dropped Image \(UUID().uuidString.prefix(8)).png", into: directory)
    }

    private static func saveWebLocation(_ url: URL, into directory: URL) -> URL? {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: ["URL": url.absoluteString],
            format: .xml,
            options: 0
        ) else { return nil }
        let host = url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "Web Link"
        return write(data, named: "\(host) \(UUID().uuidString.prefix(8)).webloc", into: directory)
    }

    private static func write(_ data: Data, named name: String, into directory: URL) -> URL? {
        let url = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// Gathers the URLs of one drop, which arrive on background queues, and hands them over in drop order on main.
private nonisolated final class FileURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL?]
    private var remaining: Int
    private let completion: @MainActor ([URL]) -> Void

    init(count: Int, completion: @escaping @MainActor ([URL]) -> Void) {
        urls = Array(repeating: nil, count: count)
        remaining = count
        self.completion = completion
    }

    func set(_ url: URL?, at index: Int) {
        lock.lock()
        urls[index] = url
        remaining -= 1
        let finished = remaining == 0 ? urls.compactMap { $0 } : nil
        lock.unlock()

        guard let finished else { return }
        let completion = completion
        DispatchQueue.main.async {
            MainActor.assumeIsolated { completion(finished) }
        }
    }
}
