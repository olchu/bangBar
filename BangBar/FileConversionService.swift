import Combine
import Foundation

/// Conversion jobs started from the file shelf. Owned by `HoverPanel`, so jobs keep running while the panel is closed.
@MainActor
final class FileConversionService: ObservableObject {
    /// Its own observable, so a progress tick redraws its card and not the whole shelf.
    final class Job: ObservableObject, Identifiable {
        let sourceName: String
        let format: ConversionFormat
        fileprivate let source: URL
        fileprivate let destination: URL
        @Published fileprivate(set) var progress = 0.0
        @Published fileprivate(set) var failure: String?
        fileprivate var task: Task<Void, Never>?

        fileprivate init(source: URL, format: ConversionFormat, destination: URL) {
            sourceName = source.lastPathComponent
            self.source = source
            self.format = format
            self.destination = destination
        }
    }

    /// Encoders such as libx264 and libvpx already use every core; more jobs at once only compete.
    private static let maximumRunningJobs = 2

    @Published private(set) var jobs: [Job] = []
    @Published private(set) var ffmpeg: FFmpeg?

    private let shelf: FileShelfService
    private var queue: [Job] = []
    private var runningCount = 0

    init(shelf: FileShelfService) {
        self.shelf = shelf
        Task {
            ffmpeg = await Task.detached(priority: .utility) { FFmpeg.locate() }.value
        }
    }

    /// The formats every file can be converted to; empty when the files are of different kinds or none is supported.
    func formats(for urls: [URL]) -> [ConversionFormat] {
        let kinds = Set(urls.map(ConversionKind.of))
        guard kinds.count == 1, let kind = kinds.first ?? nil else { return [] }
        return ConversionFormat.catalog(for: kind).filter { $0.isAvailable(with: ffmpeg) }
    }

    func start(_ urls: [URL], as format: ConversionFormat) {
        for source in urls {
            let job = Job(source: source, format: format, destination: reserveDestination(for: source, fileExtension: format.fileExtension))
            jobs.insert(job, at: 0)
            queue.append(job)
        }
        startQueuedJobs()
    }

    func cancel(_ job: Job) {
        if let index = queue.firstIndex(where: { $0 === job }) {
            queue.remove(at: index)
            jobs.removeAll { $0 === job }
        } else {
            job.task?.cancel()
        }
    }

    func dismiss(_ job: Job) {
        jobs.removeAll { $0 === job }
    }

    private func startQueuedJobs() {
        while runningCount < Self.maximumRunningJobs, !queue.isEmpty {
            let job = queue.removeFirst()
            runningCount += 1
            let ffmpeg = ffmpeg
            let throttle = ProgressThrottle()
            job.task = Task {
                do {
                    try await FileConverter.convert(job.source, to: job.format, destination: job.destination, ffmpeg: ffmpeg) { progress in
                        guard throttle.shouldReport(progress) else { return }
                        Task { @MainActor in job.progress = progress }
                    }
                    // Image conversions never check for cancellation, so a cancel can come back as a success.
                    guard !Task.isCancelled else {
                        try? FileManager.default.removeItem(at: job.destination)
                        throw CancellationError()
                    }
                    jobs.removeAll { $0 === job }
                    shelf.add([job.destination])
                } catch is CancellationError {
                    jobs.removeAll { $0 === job }
                } catch {
                    job.failure = error.localizedDescription
                }
                runningCount -= 1
                startQueuedJobs()
            }
        }
    }

    /// Next to the source with the new extension, never over an existing file or another job's output. A copy BangBar
    /// made of a dropped browser image or link writes into the shelf's own imports; an unwritable folder falls back
    /// to Downloads.
    private func reserveDestination(for source: URL, fileExtension: String) -> URL {
        let fileManager = FileManager.default
        let sourceDirectory = source.deletingLastPathComponent()
        let directory: URL
        if sourceDirectory.standardizedFileURL == FileShelfService.transientImportsDirectory.standardizedFileURL {
            directory = shelf.importsDirectory
        } else if fileManager.isWritableFile(atPath: sourceDirectory.path) {
            directory = sourceDirectory
        } else {
            directory = fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? shelf.importsDirectory
        }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let stem = source.deletingPathExtension().lastPathComponent
        var candidate = directory.appendingPathComponent(stem).appendingPathExtension(fileExtension)
        var index = 2
        // Case-insensitive like APFS, so photo.png and Photo.heic never share Photo.jpg.
        while fileManager.fileExists(atPath: candidate.path)
            || jobs.contains(where: { $0.destination.path.lowercased() == candidate.path.lowercased() }) {
            candidate = directory.appendingPathComponent("\(stem) \(index)").appendingPathExtension(fileExtension)
            index += 1
        }
        return candidate
    }
}

/// Passes on a progress value only when it moved by a percent: a fast audio loop reports thousands of times a second.
private nonisolated final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastReported = -1.0

    func shouldReport(_ progress: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard progress - lastReported >= 0.01 || progress >= 1 else { return false }
        lastReported = progress
        return true
    }
}
