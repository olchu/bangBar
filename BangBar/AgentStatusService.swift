import AppKit
import Combine
import CoreServices

/// What Claude Code and Codex sessions are doing, behind Settings › Widgets › AI Usage › Agent status (off by default).
/// Claude reports through BangBar's hooks into an inbox folder; Codex is read from its own session logs. Both are
/// watched with FSEvents, so nothing polls.
@MainActor
final class AgentStatusService: ObservableObject {
    /// Republished only when something shown changes, not on every tool call.
    @Published private(set) var sessions: [AgentSession] = []

    /// A session started waiting for the user, or finished a long run, while its terminal was not in front.
    var onAttention: ((AgentSession) -> Void)?
    /// BangBar's own terminal, which runs sessions of its own.
    var isBangBarTerminalShown: (() -> Bool)?
    var showBangBarTerminalTab: ((UUID) -> Void)?

    private var all: [AgentSession] = []
    private var isEnabled = false
    private var pruneTimer: Timer?
    private var settingObservation: NSKeyValueObservation?
    private lazy var reader = AgentEventReader { [weak self] events, notify in
        DispatchQueue.main.async { self?.receive(events, notify: notify) }
    }

    init() {
        settingObservation = UserDefaults.standard.observe(\.agentStatusEnabled, options: [.initial]) { [weak self] defaults, _ in
            let isEnabled = defaults.agentStatusEnabled
            DispatchQueue.main.async { self?.setEnabled(isEnabled) }
        }
    }

    func focus(_ session: AgentSession) {
        if let tab = session.bangBarTab {
            showBangBarTerminalTab?(tab)
            return
        }
        guard let bundleID = session.bundleID else { return }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Off also runs at launch, so hooks left by a build that quit while on are removed.
    private func setEnabled(_ enabled: Bool) {
        if enabled {
            guard !isEnabled else { return }
            isEnabled = true
            reader.start()
        } else {
            isEnabled = false
            reader.stop()
            update { $0.removeAll() }
        }
    }

    /// Events read just before the setting was turned off are dropped.
    private func receive(_ events: [AgentEvent], notify: Bool) {
        guard isEnabled else { return }
        apply(events, notify: notify)
    }

    private func apply(_ events: [AgentEvent], notify: Bool) {
        var noticeable: [AgentSession] = []
        update { sessions in
            for event in events {
                if let session = AgentSessions.apply(event, to: &sessions) { noticeable.append(session) }
            }
        }
        guard notify else { return }
        for session in noticeable where !isInFront(session) {
            onAttention?(session)
        }
    }

    /// Where a notice would only repeat what the user sees.
    private func isInFront(_ session: AgentSession) -> Bool {
        if session.bangBarTab != nil { return isBangBarTerminalShown?() == true }
        guard let bundleID = session.bundleID else { return false }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    private func update(_ change: (inout [AgentSession]) -> Void) {
        change(&all)
        if all.count != sessions.count || zip(all, sessions).contains(where: { !$0.looksSame(as: $1) }) {
            sessions = all
        }
        updatePruneTimer()
    }

    /// Runs only while there are sessions to expire.
    private func updatePruneTimer() {
        guard !all.isEmpty else {
            pruneTimer?.invalidate()
            pruneTimer = nil
            return
        }
        guard pruneTimer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.update { AgentSessions.prune(&$0, now: Date()) }
            }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer
    }
}

/// Sets up, reads and tears down on its own queue, where FSEvents delivers too: a first read of a Codex log can be
/// a megabyte, and the steps stay in order when the setting is flipped quickly.
nonisolated final class AgentEventReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "BangBar.AgentStatus", qos: .utility)
    private let deliver: @Sendable (_ events: [AgentEvent], _ notify: Bool) -> Void
    // Touched only on `queue`.
    private var inboxWatcher: FileEventWatcher?
    private var codexWatcher: FileEventWatcher?
    private var codexLogs: [String: CodexLog] = [:]

    private struct CodexLog {
        var offset: UInt64
        var cwd: String?
        /// Codex may still be writing `session_meta` when the log is first seen.
        var hasReadFirstLine = false
    }

    init(deliver: @escaping @Sendable (_ events: [AgentEvent], _ notify: Bool) -> Void) {
        self.deliver = deliver
    }

    func start() {
        queue.async { [self] in
            // Settings › Widgets › AI Usage shows whether the hooks are in place.
            try? AgentHookInstaller.install()
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: AgentHookInstaller.inbox, withIntermediateDirectories: true)
            // Events left from before a restart are stale.
            for file in (try? fileManager.contentsOfDirectory(at: AgentHookInstaller.inbox, includingPropertiesForKeys: nil)) ?? [] {
                try? fileManager.removeItem(at: file)
            }
            inboxWatcher = FileEventWatcher(path: AgentHookInstaller.inbox.path, queue: queue, latency: 0.2, fileEvents: false) { [weak self] _ in
                self?.readInbox()
            }
            let codexSessions = AgentHookInstaller.codexHome.appendingPathComponent("sessions").path
            if fileManager.fileExists(atPath: codexSessions) {
                codexWatcher = FileEventWatcher(path: codexSessions, queue: queue, latency: 1, fileEvents: true) { [weak self] paths in
                    self?.readCodexLogs(paths)
                }
            }
        }
    }

    /// Removing the inbox also silences hooks that could not be removed: the script does nothing without it.
    func stop() {
        queue.async { [self] in
            try? AgentHookInstaller.uninstall()
            try? FileManager.default.removeItem(at: AgentHookInstaller.inbox)
            inboxWatcher = nil
            codexWatcher = nil
            codexLogs.removeAll()
        }
    }

    private func readInbox() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: AgentHookInstaller.inbox,
            includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        let events = files.filter { $0.pathExtension == "json" }.compactMap { file -> AgentEvent? in
            defer { try? FileManager.default.removeItem(at: file) }
            let time = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            return (try? Data(contentsOf: file)).flatMap { AgentSessions.claudeEvent(from: $0, time: time) }
        }
        if !events.isEmpty { deliver(events.sorted { $0.time < $1.time }, true) }
    }

    /// Reads what each changed log gained since it was last read. A log seen for the first time is read from its
    /// last 64 KB and only its latest event counts: enough to tell whether a task is running, without replaying
    /// old notices.
    private func readCodexLogs(_ paths: [String]) {
        for path in Set(paths) where path.hasSuffix(".jsonl") && path.contains("/rollout-") {
            guard let handle = FileHandle(forReadingAtPath: path) else { continue }
            defer { try? handle.close() }
            guard let size = try? handle.seekToEnd() else { continue }

            let isNew = codexLogs[path] == nil
            var log = codexLogs[path] ?? CodexLog(offset: size > 65_536 ? size - 65_536 : 0)
            if !log.hasReadFirstLine, let line = Self.firstLine(of: handle) {
                log.hasReadFirstLine = true
                log.cwd = AgentSessions.codexCWD(fromFirstLine: line)
            }
            defer { codexLogs[path] = log }
            guard size > log.offset else { continue }

            try? handle.seek(toOffset: log.offset)
            let data = handle.readData(ofLength: Int(size - log.offset))
            // Only whole lines; a line still being written is read next time.
            guard let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else { continue }
            log.offset += UInt64(lastNewline - data.startIndex + 1)

            let sessionID = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            let events = String(decoding: data[..<lastNewline], as: UTF8.self).split(separator: "\n").compactMap {
                AgentSessions.codexEvent(fromLine: $0, sessionID: sessionID, cwd: log.cwd)
            }
            if isNew {
                if let last = events.last { deliver([last], false) }
            } else if !events.isEmpty {
                deliver(events, true)
            }
        }
    }

    /// `session_meta` carries the whole system prompt, so it is read in chunks up to its end, within 1 MB.
    private static func firstLine(of handle: FileHandle) -> Data? {
        try? handle.seek(toOffset: 0)
        var line = Data()
        while line.count < 1_048_576 {
            let chunk = handle.readData(ofLength: 65_536)
            if let newline = chunk.firstIndex(of: UInt8(ascii: "\n")) {
                return line + chunk[..<newline]
            }
            guard !chunk.isEmpty else { return nil }
            line += chunk
        }
        return nil
    }
}

/// An FSEvents stream on a folder, delivering changed paths on `queue`. Released on that queue.
nonisolated final class FileEventWatcher {
    private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void

    init?(path: String, queue: DispatchQueue, latency: CFTimeInterval, fileEvents: Bool, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FileEventWatcher>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            watcher.handler(Array(array.prefix(count)))
        }
        // IgnoreSelf: BangBar deleting the files it read would otherwise wake the stream again.
        var flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf)
        if fileEvents { flags |= UInt32(kFSEventStreamCreateFlagFileEvents) }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags
        ) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
