import Foundation

/// One long-lived interactive `osascript`. Launching a new process per script costs about 90 ms; a warm one
/// answers in about a millisecond. Used by one thread at a time.
nonisolated final class AppleScriptSession: @unchecked Sendable {
    enum Reply {
        case result(AppleScriptResult)
        /// The script did not reach osascript, so running it again elsewhere cannot repeat its effects.
        case notDelivered
    }

    private let process = Process()
    private let input = Pipe()
    private let terminal: Int32

    init?() {
        // osascript buffers its replies until it exits unless it writes to a terminal.
        var terminal: Int32 = -1
        var processSide: Int32 = -1
        guard openpty(&terminal, &processSide, nil, nil, nil) == 0 else { return nil }
        var attributes = termios()
        tcgetattr(processSide, &attributes)
        cfmakeraw(&attributes)
        tcsetattr(processSide, TCSANOW, &attributes)

        let inputDescriptor = input.fileHandleForWriting.fileDescriptor
        // The embedded terminal forks: a copy of these held by a shell would keep osascript alive after the app quits.
        for descriptor in [terminal, inputDescriptor, input.fileHandleForReading.fileDescriptor, processSide] {
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        }
        _ = fcntl(inputDescriptor, F_SETNOSIGPIPE, 1)

        self.terminal = terminal
        let output = FileHandle(fileDescriptor: processSide, closeOnDealloc: true)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "AppleScript", "-i", "-s", "ho"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            close(terminal)
            return nil
        }
        try? output.close()
        try? input.fileHandleForReading.close()
    }

    /// osascript exits by itself once its input closes.
    deinit {
        try? input.fileHandleForWriting.close()
        close(terminal)
    }

    /// Blocks until the script finishes.
    func run(_ source: String) -> Reply {
        let marker = UUID().uuidString
        guard write("run script \(Self.literal(source))\n\"\(marker)\"\n") else { return .notDelivered }
        guard let output = read(until: "=> \(marker)\n") else {
            return .result(.failure("osascript exited unexpectedly"))
        }
        if output.isEmpty { return .result(.success("")) }
        if output.hasPrefix("=> ") {
            return .result(.success(String(output.dropFirst(3).dropLast())))
        }
        let message = output.hasPrefix("!! ") ? String(output.dropFirst(3)) : output
        return .result(.failure(message.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    private static func literal(_ source: String) -> String {
        let escaped = source
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private func write(_ text: String) -> Bool {
        do {
            try input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
            return true
        } catch {
            return false
        }
    }

    private func read(until ending: String) -> String? {
        let ending = Data(ending.utf8)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while output.suffix(ending.count) != ending {
            let count = Darwin.read(terminal, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            output.append(contentsOf: buffer[..<count])
        }
        return String(decoding: output.dropLast(ending.count), as: UTF8.self)
    }
}

/// Idle sessions, reused newest first. A script that hangs keeps only its own session busy.
nonisolated final class AppleScriptSessionPool: @unchecked Sendable {
    static let shared = AppleScriptSessionPool()

    private static let maximumIdleTime: TimeInterval = 60
    /// One for polling and one for commands; each costs about 25 MB while it lives.
    private static let maximumIdleCount = 2

    private let lock = NSLock()
    private var idle: [(session: AppleScriptSession, since: Date)] = []
    private var isCleanupScheduled = false

    func take() -> AppleScriptSession? {
        lock.withLock { idle.popLast()?.session } ?? AppleScriptSession()
    }

    func giveBack(_ session: AppleScriptSession) {
        lock.withLock {
            guard idle.count < Self.maximumIdleCount else { return }
            idle.append((session, Date()))
            scheduleCleanup()
        }
    }

    private func scheduleCleanup() {
        guard !isCleanupScheduled, !idle.isEmpty else { return }
        isCleanupScheduled = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.maximumIdleTime) { [self] in
            lock.withLock {
                isCleanupScheduled = false
                let cutoff = Date().addingTimeInterval(-Self.maximumIdleTime)
                idle.removeAll { $0.since <= cutoff }
                scheduleCleanup()
            }
        }
    }
}
