import Foundation

/// Built-in Claude Code commands that run inside the CLI without starting a model turn.
/// The HUD must not treat these as prompts: no "turn finished" event ever follows them.
public enum SlashCommand {
    static let local: Set<String> = [
        "add-dir", "agents", "bashes", "bug", "clear", "compact", "config", "context", "cost", "doctor", "effort",
        "exit", "export", "fast", "feedback", "help", "hooks", "ide", "login", "logout", "mcp", "memory", "model",
        "output-style", "permissions", "plugin", "quit", "release-notes", "rename", "resume", "rewind", "status",
        "statusline", "tasks", "terminal-setup", "theme", "todos", "usage", "vim",
    ]

    /// True when a "prompt" was injected by Claude Code itself (a helper agent handing back
    /// its result, a background-task notice), not typed by the user.
    public static func isInjected(_ prompt: String) -> Bool {
        let trimmed = prompt.drop { $0.isWhitespace }
        return ["<agent-message", "<task-notification", "<system-reminder"].contains { trimmed.hasPrefix($0) }
    }

    /// Internal tools that are plumbing, not work worth showing.
    public static let hiddenTools: Set<String> = ["SubagentHandback"]

    /// True when `prompt` is one of the built-in local commands (with or without arguments).
    public static func isLocal(_ prompt: String) -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return false }
        let name = trimmed.dropFirst().prefix { !$0.isWhitespace }
        return local.contains(String(name))
    }
}

/// One slice of the command wheel.
public struct WheelItem: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Type this text into Claude and press Return.
        case type(String)
        /// Send these raw key bytes (no Return).
        case keys(String)
        /// Close the wheel and do nothing.
        case dismiss
    }
    public enum Kind: Equatable, Sendable {
        case fire(Outcome)
        /// Opens a further ring; `initial` is the slice selected on entry.
        case ring([WheelItem], initial: Int)
    }

    public let title: String
    public let hint: String
    public let kind: Kind
    /// For the user's own commands: what the command says about itself, when it says anything.
    public let overview: String?
    /// True for the user's own commands, which get the overview panel.
    public let isCustom: Bool

    public init(_ title: String, _ hint: String, _ kind: Kind, overview: String? = nil, isCustom: Bool = false) {
        self.title = title
        self.hint = hint
        self.kind = kind
        self.overview = overview
        self.isCustom = isCustom
    }

    public var opensRing: Bool { if case .ring = kind { return true } else { return false } }
}

/// The command wheel's behaviour, free of drawing: rings, selection, what a pick does.
/// The slice list below is the one place to edit when Claude Code's commands change.
public struct CommandWheel: Equatable, Sendable {
    private var rings: [[WheelItem]]
    private var path: [Int] = []
    public private(set) var selected = 0

    public init(custom: [String]) {
        self.init(commands: custom.map { CustomCommand(name: $0) })
    }

    public init(commands custom: [CustomCommand]) {
        func command(_ title: String, _ hint: String, _ text: String) -> WheelItem {
            WheelItem(title, hint, .fire(.type(text)))
        }
        var root: [WheelItem] = [
            WheelItem("MODEL", "Switch model", .ring([
                command("FABLE", "Most capable", "/model fable"),
                command("OPUS", "Strong all-rounder", "/model opus"),
                command("SONNET", "Fast and capable", "/model sonnet"),
                command("HAIKU", "Fastest and cheapest", "/model haiku"),
                command("DEFAULT", "Your account's default", "/model default"),
            ], initial: 0)),
            WheelItem("EFFORT", "How hard Claude thinks", .ring([
                command("LOW", "Quick answers", "/effort low"),
                command("MEDIUM", "Balanced", "/effort medium"),
                command("HIGH", "Thinks longer", "/effort high"),
                command("XHIGH", "Thinks much longer", "/effort xhigh"),
                command("MAX", "Maximum thinking", "/effort max"),
            ], initial: 1)),
            WheelItem("MODE", "Cycle permission mode", .fire(.keys("\u{1B}[Z"))),
            command("COMPACT", "Summarise to free up context", "/compact"),
            WheelItem("CLEAR", "Forget this conversation", .ring([
                WheelItem("KEEP IT", "Close without clearing", .fire(.dismiss)),
                command("CLEAR IT", "Discard the conversation", "/clear"),
            ], initial: 0)),
            command("RESUME", "Pick a past conversation", "/resume"),
            command("CONTEXT", "Show what fills the context", "/context"),
        ]
        if !custom.isEmpty {
            root.append(WheelItem("MINE", "Your own commands", .ring(
                custom.map { WheelItem("/\($0.name)", "Run /\($0.name)", .fire(.type("/\($0.name)")), overview: $0.overview, isCustom: true) },
                initial: 0)))
        }
        rings = [root]
    }

    public var items: [WheelItem] { rings[rings.count - 1] }
    public var depth: Int { rings.count }
    public var selectedItem: WheelItem { items[selected] }

    public mutating func rotate(_ delta: Int) {
        selected = ((selected + delta) % items.count + items.count) % items.count
    }

    public mutating func select(_ index: Int) {
        if items.indices.contains(index) { selected = index }
    }

    /// Picks the selected slice. Returns what to do, or nil when it opened a further ring.
    public mutating func activate() -> WheelItem.Outcome? {
        switch selectedItem.kind {
        case .fire(let outcome):
            return outcome
        case .ring(let items, let initial):
            guard !items.isEmpty else { return .dismiss }
            path.append(selected)
            rings.append(items)
            selected = items.indices.contains(initial) ? initial : 0
            return nil
        }
    }

    /// Steps back one ring. Returns false at the root, meaning "close the wheel".
    public mutating func back() -> Bool {
        guard rings.count > 1 else { return false }
        rings.removeLast()
        selected = path.removeLast()
        return true
    }

    /// Which slice a point lies in, given its offset from the wheel's centre in screen
    /// coordinates (y downward). Slice 0 is centred straight up; slices run clockwise.
    public static func slice(dx: Double, dy: Double, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let width = 2 * Double.pi / Double(count)
        var angle = atan2(dx, -dy) + width / 2     // 0 = up, clockwise positive
        if angle < 0 { angle += 2 * .pi }
        return min(count - 1, Int(angle / width))
    }
}

/// One of the user's own slash commands.
public struct CustomCommand: Equatable, Sendable {
    public var name: String
    /// The `description` from the command file's header, if it has one.
    public var overview: String?

    public init(name: String, overview: String? = nil) {
        self.name = name
        self.overview = overview
    }
}

/// Finds the user's own slash commands. Reads directory listings and the header at
/// the top of each command file, for its description; nothing else in the files.
public enum CustomCommands {
    public static let limit = 12
    static let overviewLimit = 420
    static let headerBytes = 8 * 1024

    public static func discover(project: URL, home: URL) -> [String] {
        discoverCommands(project: project, home: home).map(\.name)
    }

    public static func discoverCommands(project: URL, home: URL) -> [CustomCommand] {
        var seen = Set<String>()
        var result: [CustomCommand] = []
        for base in [project, home] {
            let found = (commands(in: base.appendingPathComponent(".claude/commands"))
                + skills(in: base.appendingPathComponent(".claude/skills"))).sorted { $0.name < $1.name }
            for command in found where seen.insert(command.name).inserted { result.append(command) }
        }
        return Array(result.prefix(limit))
    }

    private static func isUsable(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ":" }
    }

    private static func commands(in folder: URL) -> [CustomCommand] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }.filter(isUsable)
            .map { CustomCommand(name: $0, overview: overview(of: folder.appendingPathComponent($0 + ".md"))) }
    }

    private static func skills(in folder: URL) -> [CustomCommand] {
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return dirs.compactMap { name in
            let file = folder.appendingPathComponent(name).appendingPathComponent("SKILL.md")
            guard isUsable(name), FileManager.default.fileExists(atPath: file.path) else { return nil }
            return CustomCommand(name: name, overview: overview(of: file))
        }
    }

    private static func overview(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: headerBytes)) ?? Data()
        return description(inHeaderOf: String(decoding: data, as: UTF8.self))
    }

    /// Pulls `description` out of the `---` header at the top of a command file. Handles a
    /// value on the same line (quoted or not) and a block value on the indented lines below.
    static func description(inHeaderOf text: String) -> String? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        lines.removeFirst()
        guard let end = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return nil }
        let header = Array(lines[..<end])
        guard let at = header.firstIndex(where: { $0.hasPrefix("description:") }) else { return nil }

        var value = String(header[at].dropFirst("description:".count)).trimmingCharacters(in: .whitespaces)
        if value.isEmpty || [">", "|", ">-", "|-", ">+", "|+"].contains(value) {
            // A block: every following line that is indented (or blank) belongs to it.
            let block = header[(at + 1)...].prefix { $0.isEmpty || $0.first == " " || $0.first == "\t" }
            value = block.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        } else if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
            value = String(value.dropFirst().dropLast())
        }
        value = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !value.isEmpty else { return nil }
        return value.count > overviewLimit ? String(value.prefix(overviewLimit - 1)) + "…" : value
    }
}
