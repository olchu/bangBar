import Foundation

@main
struct AgentHookInstallerTests {
    static func main() {
        let realSettingsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        let original = (try? Data(contentsOf: realSettingsURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            ?? ["hooks": ["Stop": [["hooks": [["type": "command", "command": "other-tool stop"]]]]], "model": "opus"]

        let installed = AgentHookInstaller.installing(into: original, scriptPath: "/tmp/x/bangbar-agent-hook")
        expect(AgentHookInstaller.isInstalled(in: installed), "hooks are installed")
        let hooks = installed["hooks"] as! [String: Any]
        for (event, argument) in AgentHookInstaller.events {
            let commands = (hooks[event] as! [Any]).flatMap { (($0 as! [String: Any])["hooks"] as! [Any]) }
                .compactMap { ($0 as! [String: Any])["command"] as? String }
            expect(commands.filter { $0.contains("bangbar-agent-hook") } == ["\"/tmp/x/bangbar-agent-hook\" \(argument)"],
                   "one BangBar command for \(event)")
        }

        let twice = AgentHookInstaller.installing(into: installed, scriptPath: "/tmp/x/bangbar-agent-hook")
        expect(NSDictionary(dictionary: twice).isEqual(to: installed), "installing again changes nothing")

        let removed = AgentHookInstaller.removing(from: installed)
        expect(!AgentHookInstaller.isInstalled(in: removed), "hooks are removed")
        expect(NSDictionary(dictionary: removed).isEqual(to: original), "removing restores every other tool's hooks exactly")

        expect(AgentHookInstaller.isCurrent(in: installed, scriptPath: "/tmp/x/bangbar-agent-hook"), "installed hooks are current")
        var reordered = installed
        var reorderedHooks = hooks
        reorderedHooks["Stop"] = (hooks["Stop"] as! [Any]) + [["hooks": [["type": "command", "command": "later-tool stop"]]]]
        reordered["hooks"] = reorderedHooks
        expect(AgentHookInstaller.isCurrent(in: reordered, scriptPath: "/tmp/x/bangbar-agent-hook"), "another tool's later entry needs no rewrite")
        expect(!AgentHookInstaller.isCurrent(in: installed, scriptPath: "/tmp/y/bangbar-agent-hook"), "a moved script is not current")
        let withEmpty: [String: Any] = ["hooks": ["Stop": [["hooks": []]], "PreToolUse": []]]
        expect(NSDictionary(dictionary: AgentHookInstaller.removing(from: withEmpty)).isEqual(to: withEmpty), "other tools' empty entries are kept")
        print("PASS: settings merge (\(((original["hooks"] as? [String: Any]) ?? [:]).count) existing hook events kept)")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-hook-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent(AgentHookInstaller.scriptName)
        let inbox = folder.appendingPathComponent("inbox")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! AgentHookInstaller.script.write(to: script, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        func run(_ argument: String, input: String) -> Int32 {
            let process = Process()
            process.executableURL = script
            process.arguments = [argument]
            process.environment = ["__CFBundleIdentifier": "com.apple.Terminal", "BANGBAR_TERMINAL_TAB": "", "PATH": "/usr/bin:/bin"]
            let pipe = Pipe()
            process.standardInput = pipe
            try! process.run()
            pipe.fileHandleForWriting.write(Data(input.utf8))
            try! pipe.fileHandleForWriting.close()
            process.waitUntilExit()
            return process.terminationStatus
        }
        func inboxFiles() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? [] }

        let permission = #"{"session_id":"abc","cwd":"/Users/me/my proj","hook_event_name":"Notification","message":"Claude needs your \"permission\" to use Bash"}"#
        expect(run("permission", input: permission) == 0 && inboxFiles().isEmpty, "without an inbox the script records nothing")

        try! FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        expect(run("permission", input: permission) == 0, "the script exits 0")
        var files = inboxFiles()
        expect(files.count == 1 && files[0].hasSuffix("-permission.json"), "the script leaves one finished event file, got \(files)")
        let event = try! JSONSerialization.jsonObject(with: Data(contentsOf: inbox.appendingPathComponent(files[0]))) as! [String: String]
        expect(event == [
            "event": "permission", "bundle": "com.apple.Terminal", "tab": "", "session_id": "abc",
            "cwd": "/Users/me/my proj", "message": #"Claude needs your "permission" to use Bash"#,
        ], "the event keeps the session, folder, message and terminal, got \(event)")
        try! FileManager.default.removeItem(at: inbox.appendingPathComponent(files[0]))

        let output = String(repeating: "x", count: 200_000)
        let postTool = #"{"session_id":"abc","cwd":"/Users/me/my proj","tool_name":"Bash","tool_response":{"stdout":"\#(output)"}}"#
        expect(run("post-tool", input: postTool) == 0, "a large tool output is drained")
        files = inboxFiles()
        let small = (try? Data(contentsOf: inbox.appendingPathComponent(files.first ?? "")))?.count ?? .max
        expect(files.count == 1 && small < 400, "a tool call is recorded without its output (\(small) bytes)")
        print("PASS: hook script")
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}
