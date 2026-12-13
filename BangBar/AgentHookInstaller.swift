import Foundation

/// Adds BangBar's hooks to Claude Code's settings and removes them again, never touching other tools' hooks:
/// Claude Code runs every hook registered for an event, so BangBar's entries sit next to them.
nonisolated enum AgentHookInstaller {
    static let scriptName = "bangbar-agent-hook"

    static let events: [(event: String, argument: String)] = [
        ("UserPromptSubmit", "prompt"),
        ("PostToolUse", "post-tool"),
        ("Notification", "notify"),
        ("PermissionRequest", "permission"),
        ("Stop", "stop"),
        ("StopFailure", "stop-failure"),
        ("SessionEnd", "session-end"),
    ]

    static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("BangBar/AgentStatus", isDirectory: true)
    }

    /// Next to the script, which finds it from its own path: one place decides where events go.
    static var inbox: URL { directory.appendingPathComponent("inbox", isDirectory: true) }
    static var scriptURL: URL { directory.appendingPathComponent(scriptName) }

    static var claudeSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    /// Honors `CODEX_HOME`, like the AI Usage quota.
    static var codexHome: URL {
        let path = ProcessInfo.processInfo.environment["CODEX_HOME"].map { ($0 as NSString).expandingTildeInPath }
            ?? (NSHomeDirectory() as NSString).appendingPathComponent(".codex")
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static var isClaudeInstalled: Bool {
        FileManager.default.fileExists(atPath: claudeSettingsURL.deletingLastPathComponent().path)
    }

    static var isCodexInstalled: Bool {
        FileManager.default.fileExists(atPath: codexHome.appendingPathComponent("sessions").path)
    }

    /// The settings with BangBar's entries added once per event, after any earlier ones of its own are removed.
    static func installing(into settings: [String: Any], scriptPath: String) -> [String: Any] {
        var settings = removing(from: settings)
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for (event, argument) in events {
            var entries = hooks[event] as? [Any] ?? []
            entries.append(["hooks": [["type": "command", "command": command(scriptPath: scriptPath, argument: argument)]]])
            hooks[event] = entries
        }
        settings["hooks"] = hooks
        return settings
    }

    /// The settings without BangBar's entries; events left with no entries by that are dropped, the rest kept as
    /// they were (other tools' empty entries too).
    static func removing(from settings: [String: Any]) -> [String: Any] {
        guard var hooks = settings["hooks"] as? [String: Any] else { return settings }
        var removedAny = false
        for (event, value) in hooks {
            guard let entries = value as? [Any] else { continue }
            var removedHere = false
            let kept = entries.compactMap { entry -> Any? in
                guard var group = entry as? [String: Any], let commands = group["hooks"] as? [Any],
                      commands.contains(where: isBangBarCommand) else { return entry }
                removedHere = true
                let others = commands.filter { !isBangBarCommand($0) }
                guard !others.isEmpty else { return nil }
                group["hooks"] = others
                return group
            }
            guard removedHere else { continue }
            removedAny = true
            hooks[event] = kept.isEmpty ? nil : kept
        }
        guard removedAny else { return settings }
        var settings = settings
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        return settings
    }

    /// Exactly one current entry per event, wherever other tools have added theirs since.
    static func isCurrent(in settings: [String: Any], scriptPath: String) -> Bool {
        let expected = Set(events.map { "\($0.event) \(command(scriptPath: scriptPath, argument: $0.argument))" })
        var found: [String] = []
        for (event, value) in settings["hooks"] as? [String: Any] ?? [:] {
            for entry in value as? [Any] ?? [] {
                for hook in (entry as? [String: Any])?["hooks"] as? [Any] ?? [] where isBangBarCommand(hook) {
                    found.append("\(event) \((hook as? [String: Any])?["command"] as? String ?? "")")
                }
            }
        }
        return found.count == expected.count && Set(found) == expected
    }

    private static func command(scriptPath: String, argument: String) -> String {
        "\"\(scriptPath)\" \(argument)"
    }

    static func isInstalled(in settings: [String: Any]) -> Bool {
        guard let hooks = settings["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { value in
            (value as? [Any])?.contains { entry in
                ((entry as? [String: Any])?["hooks"] as? [Any])?.contains(where: isBangBarCommand) == true
            } == true
        }
    }

    private static func isBangBarCommand(_ hook: Any) -> Bool {
        ((hook as? [String: Any])?["command"] as? String)?.contains(scriptName) == true
    }

    /// Records one event without slowing Claude down: it keeps only the session, folder and message from the head
    /// of the hook's JSON (a tool's whole output would otherwise be copied on every call), drains the rest so
    /// Claude's write never fails, and does nothing while BangBar is not listening (no inbox folder).
    static let script = #"""
    #!/bin/sh
    # BangBar agent status: records one Claude Code hook event. $1 is the event.
    here="${0%/*}"
    [ -d "$here/inbox" ] || { cat >/dev/null; exit 0; }
    tmp="$here/.event.$$"
    head -c 4096 | awk -v event="$1" -v bundle="${__CFBundleIdentifier:-}" -v tab="${BANGBAR_TERMINAL_TAB:-}" '
      { text = text $0 }
      function field(name,   pattern, value) {
        pattern = "\"" name "\"[ \t]*:[ \t]*\"([^\"\\\\]|\\\\.)*\""
        if (!match(text, pattern)) return ""
        value = substr(text, RSTART, RLENGTH)
        sub(/^"[^"]*"[ \t]*:[ \t]*"/, "", value)
        sub(/"$/, "", value)
        return value
      }
      END {
        printf "{\"event\":\"%s\",\"bundle\":\"%s\",\"tab\":\"%s\",\"session_id\":\"%s\",\"cwd\":\"%s\",\"message\":\"%s\"}\n",
          event, bundle, tab, field("session_id"), field("cwd"), field("message")
      }' > "$tmp"
    cat >/dev/null
    mv "$tmp" "$here/inbox/$$-$1.json" 2>/dev/null || rm -f "$tmp"
    exit 0
    """#

    enum InstallError: LocalizedError {
        case noClaude
        case unreadable

        var errorDescription: String? {
            switch self {
            case .noClaude: "Claude Code is not set up on this Mac (no ~/.claude)"
            case .unreadable: "~/.claude/settings.json could not be read"
            }
        }
    }

    /// Writes only what differs: the user's settings are not reformatted at every launch.
    static func install() throws {
        guard isClaudeInstalled else { throw InstallError.noClaude }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: inbox, withIntermediateDirectories: true)
        if (try? String(contentsOf: scriptURL, encoding: .utf8)) != script {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        }
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let settings = try readSettings()
        guard !isCurrent(in: settings, scriptPath: scriptURL.path) else { return }
        let installed = installing(into: settings, scriptPath: scriptURL.path)
        let backup = claudeSettingsURL.appendingPathExtension("bangbar-backup")
        if fileManager.fileExists(atPath: claudeSettingsURL.path), !fileManager.fileExists(atPath: backup.path) {
            try fileManager.copyItem(at: claudeSettingsURL, to: backup)
        }
        try writeSettings(installed)
    }

    static func uninstall() throws {
        guard FileManager.default.fileExists(atPath: claudeSettingsURL.path) else { return }
        let settings = try readSettings()
        guard isInstalled(in: settings) else { return }
        try writeSettings(removing(from: settings))
    }

    static func isInstalled() -> Bool {
        (try? readSettings()).map { isInstalled(in: $0) } ?? false
    }

    private static func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: claudeSettingsURL.path) else { return [:] }
        let data = try Data(contentsOf: claudeSettingsURL)
        guard let settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InstallError.unreadable
        }
        return settings
    }

    private static func writeSettings(_ settings: [String: Any]) throws {
        let data = try JSONSerialization.data(
            withJSONObject: settings,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try data.write(to: claudeSettingsURL, options: .atomic)
    }
}
