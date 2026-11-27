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

    /// Names a program to run in place of Claude Code: a stand-in for recording demos, or a build under test.
    public static let overrideEnvironmentKey = "SUNDOWN_CLAUDE"
    public static var environmentOverride: String? {
        ProcessInfo.processInfo.environment[overrideEnvironmentKey].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Returns the first candidate that exists and answers `--version` successfully.
    /// With an override, only the override is tried: a demo must never fall back to the real Claude Code.
    public static func findClaude(candidates: [String] = defaultCandidates, timeout: TimeInterval = 5,
                                  override: String? = environmentOverride,
                                  onPath: () -> String? = { pathLookup() }) -> String? {
        if let override { return runs(override, timeout: timeout) ? override : nil }
        if let known = candidates.first(where: { runs($0, timeout: timeout) }) { return known }
        // Not in the usual places (an npm or nvm install, say): ask the login shell where it is.
        guard let found = onPath(), runs(found, timeout: timeout) else { return nil }
        return found
    }

    /// Where the user's login shell finds `claude`, or nil. The shell is asked, not searched for,
    /// so whatever their profile adds to PATH counts.
    public static func pathLookup(shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
                                  timeout: TimeInterval = 6) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell.isEmpty ? "/bin/zsh" : shell)
        process.arguments = ["-l", "-c", "command -v claude"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        return absolutePath(inShellOutput: String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    /// The last line of the shell's answer that is an absolute path; profile chatter and aliases are ignored.
    static func absolutePath(inShellOutput output: String) -> String? {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("/") && !$0.contains(" ") }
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
