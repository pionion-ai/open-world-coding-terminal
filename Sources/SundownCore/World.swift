import Foundation

/// One of Claude's to-do items, shown as a mission objective.
public struct Objective: Equatable, Identifiable, Sendable {
    public enum Status: Equatable, Sendable { case pending, active, done }
    public var id: String
    public var title: String
    public var status: Status

    public init(id: String, title: String, status: Status) {
        self.id = id
        self.title = title
        self.status = status
    }
}

/// A helper agent Claude started.
public struct CrewMember: Equatable, Identifiable, Sendable {
    public var id: String
    /// Claude Code's own id for the helper, once it has reported starting.
    public var agentID: String?
    public var type: String
    public var task: String
    public var startedAt: Date
    public var finishedAt: Date?
    public var report: String?
    /// The helper's answer at fuller length, for reading after the call is accepted.
    public var detail: String?
    /// Whether the phone has already rung for this helper.
    public var rang = false

    public var isOut: Bool { finishedAt == nil }
}

/// A top-level folder of the project that Claude has touched: one block on the map.
public struct District: Equatable, Identifiable, Sendable {
    public var name: String
    public var reads = 0
    public var edits = 0
    public var lastTouched: Date
    public var lastKind: ToolKind
    /// Most recently touched file names, newest first.
    public var files: [String] = []

    public var id: String { name }
    public var visits: Int { reads + edits }
}

/// A helper agent's report arriving: what the phone shows.
public struct CrewCall: Equatable, Sendable {
    public var number: Int
    public var memberID: String
    public var type: String
    public var task: String
    /// The first line of the helper's answer.
    public var report: String?
    /// The answer at fuller length, shown once the call is accepted.
    public var detail: String?

    public init(number: Int, memberID: String, type: String, task: String, report: String?, detail: String? = nil) {
        self.number = number
        self.memberID = memberID
        self.type = type
        self.task = task
        self.report = report
        self.detail = detail
    }
}

/// How a turn or session went wrong: what the wipeout card shows.
public struct Wipeout: Equatable, Sendable {
    public var number: Int
    public var reason: String

    public init(number: Int, reason: String) {
        self.number = number
        self.reason = reason
    }
}

/// Everything beyond the basic HUD that Sundown derives from hook events.
public enum WorldEvent: Equatable, Sendable {
    case mission(String)
    case objectivesReplaced([Objective])
    case objectiveAdded(id: String, title: String)
    case objectiveUpdated(id: String, status: Objective.Status?, title: String?, removed: Bool)
    case fileTouched(path: String, kind: ToolKind)
    /// Claude asked for a helper (the tool call), with the task it was given.
    case agentStarted(id: String, type: String, task: String)
    /// The helper itself reported starting, which gives its real id.
    case agentIdentified(agentID: String, type: String)
    case agentReported(agentID: String?, type: String?, report: String?)
    /// The tool call that started a helper returned, carrying the helper's final answer.
    case agentReturned(toolUseID: String?, agentID: String?, report: String?)
    case toolFailed
    case turnFailed(reason: String)
    /// A tool call began; `label` is the line shown in the recent-moves trail.
    case toolUsed(label: String)
    case turnFinished
    case cleared
}

public struct World: Equatable, Sendable {
    public static let reportLimit = 180
    public static let detailLimit = 1500
    public static let filesPerDistrict = 5
    public static let crewLimit = 12
    public static let trailLimit = 5

    public private(set) var mission: String?
    public private(set) var objectives: [Objective] = []
    /// The latest tool calls of this mission, newest first.
    public private(set) var trail: [String] = []
    public private(set) var crew: [CrewMember] = []
    public private(set) var districts: [District] = []
    /// The block Claude touched most recently.
    public private(set) var location: String?
    public private(set) var lastCall: CrewCall?
    public private(set) var lastWipeout: Wipeout?
    /// Goes up each time a tool fails, so the mascot can stumble.
    public private(set) var stumbles = 0

    // Session totals for the game-over card.
    public private(set) var startedAt: Date?
    public private(set) var turns = 0
    public private(set) var toolCalls = 0
    public private(set) var helpersUsed = 0
    private var editedPaths = Set<String>()
    public var filesEdited: Int { editedPaths.count }

    public let projectRoot: String

    public init(projectRoot: String) {
        var root = projectRoot
        while root.count > 1 && root.hasSuffix("/") { root.removeLast() }
        self.projectRoot = root
    }

    public var activeCrew: Int { crew.filter(\.isOut).count }

    public mutating func apply(_ event: WorldEvent, now: Date) {
        if startedAt == nil { startedAt = now }
        switch event {
        case .mission(let text):
            mission = text
            // A new mission starts a fresh page: finished objectives and returned helpers leave.
            if !objectives.isEmpty, objectives.allSatisfy({ $0.status == .done }) { objectives = [] }
            crew.removeAll { !$0.isOut }
            trail = []

        case .objectivesReplaced(let list):
            objectives = list

        case .objectiveAdded(let id, let title):
            guard !objectives.contains(where: { $0.id == id }) else { return }
            objectives.append(Objective(id: id, title: title, status: .pending))

        case .objectiveUpdated(let id, let status, let title, let removed):
            guard let index = objectives.firstIndex(where: { $0.id == id }) else { return }
            if removed {
                objectives.remove(at: index)
                return
            }
            if let status { objectives[index].status = status }
            if let title, !title.isEmpty { objectives[index].title = title }

        case .fileTouched(let path, let kind):
            touch(path, kind: kind, now: now)

        case .agentStarted(let id, let type, let task):
            guard !crew.contains(where: { $0.id == id }) else { return }
            enlist(CrewMember(id: id, agentID: nil, type: type, task: task, startedAt: now))

        case .agentIdentified(let agentID, let type):
            guard !crew.contains(where: { $0.agentID == agentID }) else { return }
            // Attach the id to the oldest unidentified request of that type; if Claude
            // Code never told us about the request, the helper still joins the crew.
            if let index = crew.firstIndex(where: { $0.isOut && $0.agentID == nil && $0.type == type })
                ?? crew.firstIndex(where: { $0.isOut && $0.agentID == nil }) {
                crew[index].agentID = agentID
            } else {
                enlist(CrewMember(id: agentID, agentID: agentID, type: type, task: type, startedAt: now))
            }

        case .agentReported(let agentID, let type, let report):
            let index = crew.firstIndex { $0.isOut && agentID != nil && $0.agentID == agentID }
                ?? crew.firstIndex { $0.isOut && $0.agentID == nil && type != nil && $0.type == type }
                ?? crew.firstIndex { $0.isOut && $0.agentID == nil }
            guard let index else { return }
            // The helper stopping usually carries no answer; the answer follows a moment later
            // with the tool result or the hand-back message, and the phone rings then.
            finish(index, report: report, now: now, ring: report != nil)

        case .agentReturned(let toolUseID, let agentID, let report):
            guard let index = crew.firstIndex(where: { (agentID != nil && $0.agentID == agentID) || (toolUseID != nil && $0.id == toolUseID) }) else { return }
            // Ring once per helper, with its answer if this event brought one.
            finish(index, report: report, now: crew[index].finishedAt ?? now, ring: !crew[index].rang)

        case .toolFailed:
            stumbles += 1

        case .turnFailed(let reason):
            lastWipeout = Wipeout(number: (lastWipeout?.number ?? 0) + 1, reason: reason)

        case .toolUsed(let label):
            toolCalls += 1
            trail.insert(label, at: 0)
            trail = Array(trail.prefix(Self.trailLimit))

        case .turnFinished:
            turns += 1

        case .cleared:
            mission = nil
            objectives = []
            crew = []
            trail = []
        }
    }

    private mutating func enlist(_ member: CrewMember) {
        helpersUsed += 1
        crew.append(member)
        if crew.count > Self.crewLimit, let done = crew.firstIndex(where: { !$0.isOut }) { crew.remove(at: done) }
    }

    private mutating func finish(_ index: Int, report: String?, now: Date, ring: Bool = true) {
        crew[index].finishedAt = now
        // An event without an answer never erases one that already arrived.
        if let report {
            let short = Self.oneLine(report, limit: Self.reportLimit)
            if !short.isEmpty {
                crew[index].report = short
                let full = report.trimmingCharacters(in: .whitespacesAndNewlines)
                crew[index].detail = full.count > Self.detailLimit ? String(full.prefix(Self.detailLimit - 1)) + "…" : full
            }
        }
        if lastCall?.memberID == crew[index].id {
            // The phone is already showing this helper: let the answer catch up with it.
            lastCall?.report = crew[index].report
            lastCall?.detail = crew[index].detail
        }
        guard ring else { return }
        crew[index].rang = true
        lastCall = CrewCall(number: (lastCall?.number ?? 0) + 1, memberID: crew[index].id, type: crew[index].type, task: crew[index].task,
                            report: crew[index].report, detail: crew[index].detail)
    }

    private mutating func touch(_ path: String, kind: ToolKind, now: Date) {
        guard kind == .read || kind == .edit, !path.isEmpty else { return }
        let absolute = path.hasPrefix("/") ? path : projectRoot + "/" + path
        let name: String
        var file = (absolute as NSString).lastPathComponent
        if absolute.hasPrefix(projectRoot + "/") {
            let parts = absolute.dropFirst(projectRoot.count + 1).split(separator: "/")
            name = parts.count > 1 ? String(parts[0]) : "(top level)"
            if parts.isEmpty { file = "" }
        } else {
            name = "elsewhere"
        }
        if kind == .edit { editedPaths.insert(absolute) }

        var district = districts.first { $0.name == name } ?? District(name: name, lastTouched: now, lastKind: kind)
        if kind == .edit { district.edits += 1 } else { district.reads += 1 }
        district.lastTouched = now
        district.lastKind = kind
        if !file.isEmpty {
            district.files.removeAll { $0 == file }
            district.files.insert(file, at: 0)
            district.files = Array(district.files.prefix(Self.filesPerDistrict))
        }
        if let index = districts.firstIndex(where: { $0.name == name }) { districts[index] = district } else { districts.append(district) }
        location = name
    }

    /// Collapses text to its first non-empty line, shortened to `limit` characters.
    public static func oneLine(_ text: String, limit: Int) -> String {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }
}

/// Turns hook payloads into `WorldEvent`s. One payload can yield several.
public enum WorldParser {
    static let missionLimit = 140

    public static func parse(line: Data) -> [WorldEvent] {
        guard let dict = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let name = dict["hook_event_name"] as? String else { return [] }
        func string(_ key: String) -> String? { (dict[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }

        switch name {
        case "SessionStart":
            return dict["source"] as? String == "clear" ? [.cleared] : []

        case "UserPromptSubmit":
            guard let prompt = string("prompt"), !SlashCommand.isLocal(prompt) else { return [] }
            if SlashCommand.isInjected(prompt) {
                // A helper handing its report back to Claude: this is where the answer text lives.
                guard let handBack = handBack(prompt) else { return [] }
                return [.agentReturned(toolUseID: nil, agentID: handBack.agentID, report: handBack.report)]
            }
            let mission = World.oneLine(prompt, limit: missionLimit)
            return mission.isEmpty ? [] : [.mission(mission)]

        case "PreToolUse":
            guard let tool = string("tool_name"), !SlashCommand.hiddenTools.contains(tool) else { return [] }
            let input = dict["tool_input"] as? [String: Any] ?? [:]
            let kind = ToolKind(toolName: tool)
            var events: [WorldEvent] = [.toolUsed(label: label(kind: kind, tool: tool, input: input))]
            if kind == .read || kind == .edit,
               let path = (input["file_path"] ?? input["notebook_path"]) as? String, !path.isEmpty {
                events.append(.fileTouched(path: path, kind: kind))
            }
            if kind == .agent {
                let type = (input["subagent_type"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "helper"
                let task = (input["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? World.oneLine(input["prompt"] as? String ?? "", limit: 60)
                events.append(.agentStarted(id: string("tool_use_id") ?? UUID().uuidString, type: type, task: task.isEmpty ? type : task))
            }
            if tool == "TodoWrite", let todos = input["todos"] as? [[String: Any]] {
                events.append(.objectivesReplaced(todos.enumerated().compactMap { index, todo in
                    guard let title = (todo["content"] ?? todo["subject"]) as? String, !title.isEmpty else { return nil }
                    return Objective(id: todo["id"] as? String ?? String(index + 1), title: title,
                                     status: status(todo["status"] as? String) ?? .pending)
                }))
            }
            if tool == "TaskUpdate", let id = identifier(input["taskId"] ?? input["task_id"] ?? input["id"]) {
                let raw = input["status"] as? String
                events.append(.objectiveUpdated(id: id, status: status(raw), title: input["subject"] as? String,
                                                removed: raw == "deleted"))
            }
            return events

        case "PostToolUse":
            guard ToolKind(toolName: string("tool_name") ?? "") == .agent else { return [] }
            let response = dict["tool_response"] as? [String: Any]
            // A helper started in the background returns at once, long before it is done.
            if let status = response?["status"] as? String, status != "completed" { return [] }
            // Newer versions put the answer in `handbackReport` and leave only a pointer in `content`.
            var report = text(response?["handbackReport"]) ?? text(response?["content"])
            if let pointer = report, pointer.hasPrefix("This agent's report was delivered") { report = nil }
            return [.agentReturned(toolUseID: string("tool_use_id"), agentID: response?["agentId"] as? String, report: report)]

        case "TaskCreated":
            guard let id = identifier(dict["task_id"]), let subject = string("task_subject") else { return [] }
            return [.objectiveAdded(id: id, title: subject)]

        case "TaskCompleted":
            guard let id = identifier(dict["task_id"]) else { return [] }
            return [.objectiveUpdated(id: id, status: .done, title: nil, removed: false)]

        case "SubagentStart":
            guard let id = string("agent_id") else { return [] }
            return [.agentIdentified(agentID: id, type: string("agent_type") ?? "helper")]

        case "SubagentStop":
            return [.agentReported(agentID: string("agent_id"), type: string("agent_type"), report: string("last_assistant_message"))]

        case "PostToolUseFailure":
            return dict["is_interrupt"] as? Bool == true ? [] : [.toolFailed]

        case "StopFailure":
            return [.turnFailed(reason: failureReason(string("error"), details: string("error_details")))]

        case "Stop":
            return [.turnFinished]

        default:
            return []
        }
    }

    /// Pulls the helper's id and report out of a hand-back message such as
    /// `<agent-message from="ID">…The report follows:\n  text…</agent-message>`.
    static func handBack(_ prompt: String) -> (agentID: String, report: String?)? {
        guard let open = prompt.range(of: "<agent-message from=\""),
              let close = prompt[open.upperBound...].firstIndex(of: "\"") else { return nil }
        let agentID = String(prompt[open.upperBound..<close])
        guard !agentID.isEmpty else { return nil }
        var body = prompt[close...]
        if let marker = body.range(of: "The report follows:") { body = body[marker.upperBound...] } else { return (agentID, nil) }
        if let end = body.range(of: "</agent-message>") { body = body[..<end.lowerBound] }
        // The harness indents every line of the report by two spaces.
        let report = body.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix("  ") ? String($0.dropFirst(2)) : String($0) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (agentID, report.isEmpty ? nil : report)
    }

    /// Text from a tool result that may be a plain string or a list of text blocks.
    private static func text(_ value: Any?) -> String? {
        if let string = value as? String { return string.isEmpty ? nil : string }
        guard let blocks = value as? [[String: Any]] else { return nil }
        let joined = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    private static func identifier(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return nil
    }

    private static func status(_ raw: String?) -> Objective.Status? {
        switch raw {
        case "pending": return .pending
        case "in_progress": return .active
        case "completed": return .done
        default: return nil
        }
    }

    private static func label(kind: ToolKind, tool: String, input: [String: Any]) -> String {
        let verbs: [ToolKind: String] = [.read: "Read", .edit: "Edit", .shell: "Run", .web: "Browse", .agent: "Dispatch"]
        let keys: [ToolKind: [String]] = [.read: ["file_path", "pattern", "path"], .edit: ["file_path", "notebook_path"],
                                          .shell: ["command"], .web: ["url", "query"], .agent: ["description"]]
        guard let verb = verbs[kind] else { return tool }
        for key in keys[kind] ?? [] {
            if let value = input[key] as? String, !value.isEmpty {
                let short = key.hasSuffix("_path") ? (value as NSString).lastPathComponent : World.oneLine(value, limit: 40)
                return "\(verb) \(short)"
            }
        }
        return verb
    }

    static func failureReason(_ error: String?, details: String?) -> String {
        let text: String
        switch error {
        case "rate_limit": text = "Rate limit reached"
        case "authentication_failed", "oauth_org_not_allowed", "cloud_credential_error": text = "Sign-in failed"
        case "account_on_hold", "billing_error": text = "Billing problem"
        case "invalid_request": text = "Request rejected"
        case "model_not_found": text = "Model not found"
        case "server_error": text = "Claude's servers are struggling"
        case "max_output_tokens": text = "The answer ran too long"
        default: text = "Something broke"
        }
        guard let details, !details.isEmpty else { return text }
        return "\(text) (\(World.oneLine(details, limit: 60)))"
    }
}
