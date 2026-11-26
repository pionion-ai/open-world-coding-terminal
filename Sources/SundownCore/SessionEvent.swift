import Foundation

public enum ToolKind: Equatable, Sendable {
    case read, edit, shell, web, agent, other

    public init(toolName: String) {
        switch toolName {
        case "Read", "Grep", "Glob", "LS", "NotebookRead": self = .read
        case "Edit", "Write", "MultiEdit", "NotebookEdit": self = .edit
        case "Bash", "BashOutput", "KillShell": self = .shell
        case "WebFetch", "WebSearch": self = .web
        case "Agent", "Task": self = .agent
        default: self = .other
        }
    }
}

public struct StatusSnapshot: Equatable, Sendable {
    public var model: String?
    public var costUSD: Double?
    /// 0...1 share of Claude's context window in use; nil when Claude has not reported it.
    public var contextFraction: Double?
    public var folder: String?
    /// Usage limits, when Claude reports them (subscription accounts, after the first reply).
    public var fiveHour: UsageLimit?
    public var week: UsageLimit?
    /// Session totals so far, when Claude reports them.
    public var linesAdded: Int?
    public var linesRemoved: Int?
    public var outputTokens: Int?

    public init(model: String? = nil, costUSD: Double? = nil, contextFraction: Double? = nil, folder: String? = nil,
                fiveHour: UsageLimit? = nil, week: UsageLimit? = nil, linesAdded: Int? = nil, linesRemoved: Int? = nil,
                outputTokens: Int? = nil) {
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
        self.outputTokens = outputTokens
        self.model = model
        self.costUSD = costUSD
        self.contextFraction = contextFraction
        self.folder = folder
        self.fiveHour = fiveHour
        self.week = week
    }
}

/// How much of one usage limit is spent, and when it resets.
public struct UsageLimit: Equatable, Sendable {
    /// 0...1 share of the limit used.
    public var fraction: Double
    public var resetsAt: Date?

    public init(fraction: Double, resetsAt: Date? = nil) {
        self.fraction = fraction
        self.resetsAt = resetsAt
    }
}

public enum SessionEvent: Equatable, Sendable {
    case sessionStart
    case promptSubmitted
    /// A built-in command such as /model was submitted; no turn follows.
    case localCommand
    case toolStarted(kind: ToolKind, name: String, target: String?)
    case toolFinished
    case needsAttention(message: String)
    case turnFinished
    /// The turn ended on an error instead of finishing.
    case turnFailed
    case agentFinished
    /// Claude Code handed Claude something itself (a helper's report, a background-task notice):
    /// Claude will now answer it, whether or not a turn was already under way.
    case handedBack
    case status(StatusSnapshot)
}

public enum EventParser {
    /// Key the hook helper wraps Claude's status-line JSON in.
    public static let statusKey = "sundown_status"
    static let targetLimit = 60

    /// Parses one line sent by the hook helper. Anything unrecognised returns nil.
    public static func parse(line: Data) -> SessionEvent? {
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: line),
              let dict = object as? [String: Any] else { return nil }

        if let wrapped = dict[statusKey] {
            guard let status = wrapped as? [String: Any] else { return nil }
            return .status(snapshot(from: status))
        }

        guard let name = dict["hook_event_name"] as? String else { return nil }
        switch name {
        case "SessionStart": return .sessionStart
        case "UserPromptSubmit":
            if let prompt = dict["prompt"] as? String {
                if SlashCommand.isLocal(prompt) { return .localCommand }
                // A helper's hand-back continues the current turn; it does not start a new one.
                if SlashCommand.isInjected(prompt) { return .handedBack }
            }
            return .promptSubmitted
        case "PreToolUse":
            guard let tool = dict["tool_name"] as? String, !SlashCommand.hiddenTools.contains(tool) else { return nil }
            let kind = ToolKind(toolName: tool)
            return .toolStarted(kind: kind, name: tool, target: target(for: kind, input: dict["tool_input"] as? [String: Any]))
        case "PostToolUse", "PostToolUseFailure": return .toolFinished
        case "StopFailure": return .turnFailed
        case "Notification":
            let message = dict["message"] as? String ?? ""
            // "Claude is waiting for your input" after a quiet minute is not a request for
            // anything: Claude is simply idle, and must not be treated as blocked on the user.
            if dict["notification_type"] as? String == "idle_prompt" || message.lowercased().contains("waiting for your input") {
                return nil
            }
            return .needsAttention(message: message)
        case "Stop": return .turnFinished
        case "SubagentStop": return .agentFinished
        default: return nil
        }
    }

    /// The text of a prompt the user submitted, or nil for any other line (including
    /// "prompts" Claude Code injects itself).
    public static func prompt(line: Data) -> String? {
        guard let dict = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              dict["hook_event_name"] as? String == "UserPromptSubmit",
              let prompt = dict["prompt"] as? String, !SlashCommand.isInjected(prompt) else { return nil }
        return prompt
    }

    private static func target(for kind: ToolKind, input: [String: Any]?) -> String? {
        guard let input else { return nil }
        let keys: [String]
        switch kind {
        case .read: keys = ["file_path", "pattern", "path", "notebook_path"]
        case .edit: keys = ["file_path", "notebook_path"]
        case .shell: keys = ["command"]
        case .web: keys = ["url", "query"]
        case .agent: keys = ["description", "subagent_type"]
        case .other: keys = []
        }
        for key in keys {
            if let value = input[key] as? String, !value.isEmpty {
                let firstLine = value.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                return String(firstLine.prefix(targetLimit))
            }
        }
        return nil
    }

    private static func snapshot(from status: [String: Any]) -> StatusSnapshot {
        let model = (status["model"] as? [String: Any])?["display_name"] as? String
        let cost = number((status["cost"] as? [String: Any])?["total_cost_usd"])
        let folder = (status["workspace"] as? [String: Any])?["current_dir"] as? String ?? status["cwd"] as? String
        let limits = status["rate_limits"] as? [String: Any]
        return StatusSnapshot(model: model, costUSD: cost,
                              contextFraction: contextFraction(status["context_window"] as? [String: Any]),
                              folder: folder,
                              fiveHour: limit(limits?["five_hour"] as? [String: Any]),
                              week: limit(limits?["seven_day"] as? [String: Any]),
                              linesAdded: number((status["cost"] as? [String: Any])?["total_lines_added"]).map { Int($0) },
                              linesRemoved: number((status["cost"] as? [String: Any])?["total_lines_removed"]).map { Int($0) },
                              outputTokens: number((status["context_window"] as? [String: Any])?["total_output_tokens"]).map { Int($0) })
    }

    private static func limit(_ window: [String: Any]?) -> UsageLimit? {
        guard let percent = number(window?["used_percentage"]) else { return nil }
        let resets = number(window?["resets_at"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        return UsageLimit(fraction: min(1, max(0, percent / 100)), resetsAt: resets)
    }

    private static func contextFraction(_ window: [String: Any]?) -> Double? {
        guard let window else { return nil }
        if let percent = number(window["used_percentage"]) {
            return min(1, max(0, percent / 100))
        }
        // Older or early-session payloads: derive it from the token counts.
        guard let size = number(window["context_window_size"]), size > 0,
              let usage = window["current_usage"] as? [String: Any] else { return nil }
        let used = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .compactMap { number(usage[$0]) }.reduce(0, +)
        return min(1, max(0, used / size))
    }

    private static func number(_ value: Any?) -> Double? {
        // JSON booleans bridge to NSNumber too; they are never a valid figure here.
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }
}
