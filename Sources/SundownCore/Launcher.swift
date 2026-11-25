import Foundation

/// Finds Claude Code and builds the command and settings Sundown starts it with.
public enum Launcher {
    public static let socketEnvironmentKey = "SUNDOWN_SOCKET"

    static let hookEvents = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                             "Notification", "Stop", "StopFailure", "SubagentStart", "SubagentStop",
                             "TaskCreated", "TaskCompleted"]

    public static var defaultCandidates: [String] {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                "\(home)/.claude/local/claude"]
    }

    /// Returns the first candidate that exists and answers `--version` successfully.
    public static func findClaude(candidates: [String] = defaultCandidates, timeout: TimeInterval = 5) -> String? {
        candidates.first { runs($0, timeout: timeout) }
    }

    private static func runs(_ path: String, timeout: TimeInterval) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return false }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
    }

    /// The extra settings layer handed to `claude --settings`: hooks and a status
    /// line that forward to the app. The user's own settings files are never touched.
    public static func settingsJSON(hookPath: String) -> Data {
        let hook = shellQuote(hookPath)
        let entry: [[String: Any]] = [["hooks": [["type": "command", "command": hook, "timeout": 2]]]]
        var hooks: [String: Any] = [:]
        for event in hookEvents { hooks[event] = entry }
        let settings: [String: Any] = [
            "hooks": hooks,
            "statusLine": ["type": "command", "command": "\(hook) status", "padding": 0],
        ]
        // Serialising a literal dictionary of strings and numbers cannot fail.
        return try! JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
    }

    /// Runs Claude through the user's login shell so it sees their usual PATH and
    /// environment. With no Claude available, returns the bare login shell.
    public static func command(shell: String, claude: String?, settingsPath: String,
                               flags: [String]) -> (executable: String, args: [String]) {
        guard let claude else { return (shell, ["-l"]) }
        return (shell, ["-l", "-i", "-c", #"exec "$0" "$@""#, claude, "--settings", settingsPath] + flags)
    }

    /// Wraps a string in single quotes so a POSIX shell reads it as one word.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
