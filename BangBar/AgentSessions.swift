import Foundation

nonisolated enum AgentKind: String, Sendable {
    case claude
    case codex

    var title: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }
}

nonisolated enum AgentState: Equatable, Sendable {
    case working
    case waiting(message: String?)
    case finished(failed: Bool)

    /// Waiting first, then working, then finished.
    var urgency: Int {
        switch self {
        case .waiting: 0
        case .working: 1
        case .finished: 2
        }
    }

    var title: String {
        switch self {
        case .working: "Working"
        case .waiting: "Needs you"
        case .finished(let failed): failed ? "Failed" : "Done"
        }
    }

    var symbolName: String {
        switch self {
        case .working: "circle.dotted"
        case .waiting: "hand.raised.fill"
        case .finished(let failed): failed ? "xmark.octagon.fill" : "checkmark.circle.fill"
        }
    }
}

nonisolated struct AgentSession: Identifiable, Equatable, Sendable {
    let id: String
    let agent: AgentKind
    var project: String
    var state: AgentState
    var stateSince: Date
    var updatedAt: Date
    /// The terminal app it runs in.
    var bundleID: String?
    /// Set only inside BangBar's own terminal, which exports the tab to the shells it starts.
    var bangBarTab: UUID?

    /// Everything the panel shows; tool calls only move `updatedAt`.
    func looksSame(as other: AgentSession) -> Bool {
        var other = other
        other.updatedAt = updatedAt
        return self == other
    }
}

/// One thing that happened to a session, read from a Claude Code hook or a Codex log line.
nonisolated struct AgentEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case state(AgentState)
        /// Claude's Notification: a permission request means waiting; "waiting for your input" after a finished
        /// reply is no news.
        case notification(String?)
        case ended
    }

    let agent: AgentKind
    let sessionID: String
    let kind: Kind
    var cwd: String?
    var bundleID: String?
    var bangBarTab: UUID?
    let time: Date

    var sessionKey: String { "\(agent.rawValue):\(sessionID)" }
}

nonisolated enum AgentSessions {
    static let finishedLifetime: TimeInterval = 15 * 60
    static let silentWorkingLifetime: TimeInterval = 30 * 60
    /// A session killed while waiting (a closed terminal window) never reports its end.
    static let silentWaitingLifetime: TimeInterval = 4 * 60 * 60
    /// A shorter run finishing is no news: it was probably a quick answer the user is watching.
    static let noticeableRun: TimeInterval = 20

    /// Applies an event; returns the session when its new state is worth a notice.
    static func apply(_ event: AgentEvent, to sessions: inout [AgentSession]) -> AgentSession? {
        let index = sessions.firstIndex { $0.id == event.sessionKey }
        let next: AgentState?
        switch event.kind {
        case .ended:
            if let index { sessions.remove(at: index) }
            return nil
        case .state(let state):
            next = state
        case .notification(let message):
            if message?.localizedCaseInsensitiveContains("permission") != true,
               let index, case .finished = sessions[index].state {
                next = nil
            } else {
                next = .waiting(message: message)
            }
        }

        var session = index.map { sessions[$0] } ?? AgentSession(
            id: event.sessionKey,
            agent: event.agent,
            project: "Session",
            state: .working,
            stateSince: event.time,
            updatedAt: event.time
        )
        if let cwd = event.cwd, !cwd.isEmpty { session.project = URL(fileURLWithPath: cwd).lastPathComponent }
        // Every event says where the session runs now: a resumed session may have moved to another terminal.
        session.bundleID = event.bundleID.flatMap { $0.isEmpty ? nil : $0 }
        session.bangBarTab = event.bangBarTab
        session.updatedAt = event.time

        let previous = index == nil ? nil : session.state
        var noticeable = false
        if var next, next != previous {
            // A permission request is followed by its Notification: one wait, one notice.
            let isSameWait: Bool
            if case .waiting(let earlier) = previous, case .waiting(let message) = next {
                isSameWait = true
                next = .waiting(message: message ?? earlier)
            } else {
                isSameWait = false
            }
            switch next {
            case .waiting: noticeable = !isSameWait
            case .finished: noticeable = previous == .working && event.time.timeIntervalSince(session.stateSince) >= noticeableRun
            case .working: break
            }
            session.state = next
            if !isSameWait { session.stateSince = event.time }
        }

        if let index {
            sessions[index] = session
        } else {
            sessions.append(session)
        }
        sort(&sessions)
        return noticeable ? session : nil
    }

    static func prune(_ sessions: inout [AgentSession], now: Date) {
        sessions.removeAll { session in
            switch session.state {
            case .finished: now.timeIntervalSince(session.stateSince) > finishedLifetime
            case .working: now.timeIntervalSince(session.updatedAt) > silentWorkingLifetime
            case .waiting: now.timeIntervalSince(session.updatedAt) > silentWaitingLifetime
            }
        }
    }

    /// By urgency, then the latest state change first; not by `updatedAt`, so tool calls do not reorder the list.
    static func sort(_ sessions: inout [AgentSession]) {
        sessions.sort {
            $0.state.urgency != $1.state.urgency ? $0.state.urgency < $1.state.urgency : $0.stateSince > $1.stateSince
        }
    }

    /// One file the hook script dropped in the inbox; `time` is when it was written.
    static func claudeEvent(from data: Data, time: Date) -> AgentEvent? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let name = object["event"],
              let sessionID = object["session_id"], !sessionID.isEmpty else { return nil }
        let message = object["message"].flatMap { $0.isEmpty ? nil : $0 }
        let kind: AgentEvent.Kind? = switch name {
        case "prompt", "post-tool": .state(.working)
        case "permission": .state(.waiting(message: message))
        case "notify": .notification(message)
        case "stop": .state(.finished(failed: false))
        case "stop-failure": .state(.finished(failed: true))
        case "session-end": .ended
        default: nil
        }
        guard let kind else { return nil }
        return AgentEvent(
            agent: .claude,
            sessionID: sessionID,
            kind: kind,
            cwd: object["cwd"],
            bundleID: object["bundle"],
            bangBarTab: object["tab"].flatMap(UUID.init(uuidString:)),
            time: time
        )
    }

    /// `item_completed` only comes while a task runs: it moves a session past an approval back to working.
    private static let codexKinds: [String: AgentEvent.Kind] = [
        "task_started": .state(.working),
        "item_completed": .state(.working),
        "task_complete": .state(.finished(failed: false)),
        "turn_aborted": .state(.finished(failed: false)),
    ]

    /// One line of a Codex session log; nil for the many lines that change nothing. Most lines are tool output
    /// and token counts, so a plain substring check skips them before any JSON is parsed.
    static func codexEvent(fromLine line: Substring, sessionID: String, cwd: String?) -> AgentEvent? {
        guard line.contains("\"event_msg\""),
              line.contains("approval") || codexKinds.keys.contains(where: { line.contains($0) }),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              object["type"] as? String == "event_msg",
              let type = (object["payload"] as? [String: Any])?["type"] as? String,
              let kind = codexKinds[type] ?? (type.contains("approval") ? .state(.waiting(message: nil)) : nil)
        else { return nil }
        let time = (object["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601) } ?? Date()
        return AgentEvent(agent: .codex, sessionID: sessionID, kind: kind, cwd: cwd, time: time)
    }

    /// Events of whole log lines. Goes over the raw bytes and makes strings only of the few lines that can matter.
    static func codexEvents(in log: Data, sessionID: String, cwd: String?) -> [AgentEvent] {
        let marker = Array("\"event_msg\"".utf8)
        let kinds = (codexKinds.keys + ["approval"]).map { Array($0.utf8) }
        let newline = UInt8(ascii: "\n")
        return log.withUnsafeBytes { bytes -> [AgentEvent] in
            guard let start = bytes.baseAddress else { return [] }
            let end = start + bytes.count
            var events: [AgentEvent] = []
            var position = start
            while let hit = memmem(position, end - position, marker, marker.count) {
                var lineStart = UnsafeRawPointer(hit)
                while lineStart > position, (lineStart - 1).load(as: UInt8.self) != newline { lineStart -= 1 }
                let lineEnd = memchr(hit, Int32(newline), end - UnsafeRawPointer(hit)).map { UnsafeRawPointer($0) } ?? end
                let length = lineEnd - lineStart
                if kinds.contains(where: { memmem(lineStart, length, $0, $0.count) != nil }),
                   let event = codexEvent(
                    fromLine: Substring(decoding: UnsafeRawBufferPointer(start: lineStart, count: length), as: UTF8.self),
                    sessionID: sessionID, cwd: cwd
                   ) {
                    events.append(event)
                }
                position = lineEnd
            }
            return events
        }
    }

    /// The project folder from a Codex log's first line, `session_meta`.
    static func codexCWD(fromFirstLine line: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "session_meta" else { return nil }
        return (object["payload"] as? [String: Any])?["cwd"] as? String
    }
}
