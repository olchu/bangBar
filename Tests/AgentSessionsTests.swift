import Foundation

@main
struct AgentSessionsTests {
    static func main() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var sessions: [AgentSession] = []
        func claude(_ name: String, _ seconds: Double, message: String? = nil, session: String = "s1", cwd: String = "/Users/me/api") -> AgentState? {
            let object = ["event": name, "bundle": "com.apple.Terminal", "tab": "", "session_id": session, "cwd": cwd, "message": message ?? ""]
            let event = AgentSessions.claudeEvent(from: try! JSONSerialization.data(withJSONObject: object), time: start.addingTimeInterval(seconds))!
            return AgentSessions.apply(event, to: &sessions)?.state
        }

        expect(claude("prompt", 0) == nil, "starting work is no news")
        expect(sessions.first?.state == .working && sessions.first?.project == "api", "a prompt starts a working session named after its folder")
        expect(claude("post-tool", 5) == nil, "another tool call changes nothing")
        expect(claude("permission", 10, message: "Claude needs your permission to use Bash") == .waiting(message: "Claude needs your permission to use Bash"), "a permission request needs the user")
        expect(claude("post-tool", 15) == nil, "work resumes after the permission")
        expect(sessions.first?.state == .working, "working again")
        expect(claude("stop", 40) == .finished(failed: false), "a long run finishing is worth a notice")
        expect(claude("notify", 100, message: "Claude is waiting for your input") == nil, "waiting for input after a reply is no news")
        expect(sessions.first?.state == .finished(failed: false), "it stays finished")
        expect(sessions.first?.bundleID == "com.apple.Terminal", "the terminal app is kept")

        expect(claude("prompt", 200) == nil && claude("stop", 205) == nil, "a quick reply finishing is no news")
        expect(claude("notify", 210, message: "Claude needs your permission to use Edit") == .waiting(message: "Claude needs your permission to use Edit"), "a permission notification means waiting")
        expect(claude("permission", 211) == nil, "the permission request behind the same wait is no news")
        expect(sessions.first?.state == .waiting(message: "Claude needs your permission to use Edit"), "the wait keeps its message")
        print("PASS: claude states and attention")

        _ = claude("prompt", 300, session: "s2", cwd: "/Users/me/web")
        expect(sessions.map(\.project) == ["api", "web"], "waiting sorts before working")
        _ = claude("session-end", 310)
        expect(sessions.map(\.project) == ["web"], "a session that ended leaves the list")
        let tab = UUID()
        let inBangBar = AgentSessions.claudeEvent(from: try! JSONSerialization.data(withJSONObject: [
            "event": "prompt", "bundle": "", "tab": tab.uuidString, "session_id": "s3", "cwd": "", "message": "",
        ]), time: start)!
        _ = AgentSessions.apply(inBangBar, to: &sessions)
        expect(sessions.contains { $0.bangBarTab == tab && $0.project == "Session" }, "BangBar's terminal tab is kept")
        _ = AgentSessions.apply(AgentEvent(agent: .claude, sessionID: "s3", kind: .ended, time: start), to: &sessions)
        AgentSessions.prune(&sessions, now: start.addingTimeInterval(300 + AgentSessions.silentWorkingLifetime + 1))
        expect(sessions.isEmpty, "a silent working session is dropped after the lifetime")
        _ = claude("permission", 400, session: "s4")
        AgentSessions.prune(&sessions, now: start.addingTimeInterval(400 + AgentSessions.silentWaitingLifetime + 1))
        expect(sessions.isEmpty, "a session left waiting for hours is dropped")
        print("PASS: ordering and lifetime")

        let logs = (try? FileManager.default.subpathsOfDirectory(atPath: NSHomeDirectory() + "/.codex/sessions")) ?? []
        if let log = logs.filter({ $0.hasSuffix(".jsonl") }).max(by: { $0.count < $1.count }),
           let text = try? String(contentsOfFile: NSHomeDirectory() + "/.codex/sessions/" + log, encoding: .utf8) {
            let lines = text.split(separator: "\n")
            let cwd = lines.first.flatMap { AgentSessions.codexCWD(fromFirstLine: Data($0.utf8)) }
            let events = lines.compactMap { AgentSessions.codexEvent(fromLine: $0, sessionID: "c1", cwd: cwd) }
            expect(cwd != nil, "the Codex log's first line names its folder")
            var codex: [AgentSession] = []
            for event in events { _ = AgentSessions.apply(event, to: &codex) }
            print("PASS: codex log (\(events.count) state events, last state \(codex.first.map { "\($0.state)" } ?? "none"))")
        } else {
            print("SKIP: no Codex logs")
        }
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}
