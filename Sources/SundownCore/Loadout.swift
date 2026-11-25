import Foundation

/// How a Claude Code session is started: the choices offered by the Loadout menu.
/// `standard` ("Default") always means "pass no flag; the user's own settings decide".
public struct Loadout: Codable, Equatable, Sendable {
    public enum Model: String, Codable, CaseIterable, Sendable { case standard = "default", fable, opus, sonnet, haiku }
    public enum Effort: String, Codable, CaseIterable, Sendable { case standard = "default", low, medium, high, xhigh, max }
    /// The modes that switch permission checks off (`bypassPermissions`, `dontAsk`) are
    /// deliberately not offered, so a stray key press cannot select them.
    public enum Permissions: String, Codable, CaseIterable, Sendable { case standard = "default", manual, acceptEdits, plan, auto }
    /// `shell` starts the user's login shell with no Claude at all.
    public enum Session: String, Codable, CaseIterable, Sendable { case new, continueLast, pick, shell }

    public var model: Model
    public var effort: Effort
    public var permissions: Permissions
    public var session: Session

    public init(model: Model = .standard, effort: Effort = .standard, permissions: Permissions = .standard, session: Session = .new) {
        self.model = model
        self.effort = effort
        self.permissions = permissions
        self.session = session
    }

    /// Values this version does not know (an older or newer file) fall back to the default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: RawRepresentable>(_ key: CodingKeys, _ fallback: T) -> T where T.RawValue == String {
            ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil).flatMap(T.init(rawValue:)) ?? fallback
        }
        model = value(.model, .standard)
        effort = value(.effort, .standard)
        permissions = value(.permissions, .standard)
        session = value(.session, .new)
    }

    /// The command-line flags for this loadout. Pass `session` to override which conversation is used.
    public func flags(session override: Session? = nil) -> [String] {
        var flags: [String] = []
        if model != .standard { flags += ["--model", model.rawValue] }
        if effort != .standard { flags += ["--effort", effort.rawValue] }
        if permissions != .standard { flags += ["--permission-mode", permissions.rawValue] }
        switch override ?? session {
        case .new, .shell: break
        case .continueLast: flags.append("--continue")
        case .pick: flags.append("--resume")
        }
        return flags
    }
}

/// Remembers the last loadout used in each folder, in one JSON file.
public final class LoadoutStore {
    private let file: URL
    private var byFolder: [String: Loadout]

    public init(file: URL) {
        self.file = file
        let data = try? Data(contentsOf: file)
        byFolder = data.flatMap { try? JSONDecoder().decode([String: Loadout].self, from: $0) } ?? [:]
    }

    public func loadout(for folder: URL) -> Loadout {
        byFolder[Self.key(folder)] ?? Loadout()
    }

    public func save(_ loadout: Loadout, for folder: URL) {
        byFolder[Self.key(folder)] = loadout
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(byFolder) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private static func key(_ folder: URL) -> String {
        let path = folder.standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

/// The Loadout menu's behaviour, free of any drawing: rows, selection, value changes.
public struct LoadoutMenu: Equatable, Sendable {
    /// `start`: before a session. `pause`: over a running session. `ended`: after Claude exited.
    public enum Mode: Equatable, Sendable { case start, pause, ended }
    public enum Action: Equatable, Sendable { case start, back, resume, restart, newSession, otherFolder }
    public enum Row: Equatable, Hashable, Sendable {
        case model, effort, permissions, session
        case action(Action)

        public var isParameter: Bool { if case .action = self { return false } else { return true } }
    }

    public let mode: Mode
    public let rows: [Row]
    public var loadout: Loadout
    public private(set) var selected: Int

    /// Model, effort and permissions mean nothing to a plain shell.
    public func applies(_ row: Row) -> Bool {
        guard mode != .pause, loadout.session == .shell else { return true }
        return row != .model && row != .effort && row != .permissions
    }

    public init(mode: Mode, loadout: Loadout) {
        self.mode = mode
        self.loadout = loadout
        switch mode {
        case .start:
            rows = [.model, .effort, .permissions, .session, .action(.start), .action(.back)]
            selected = 0
        case .ended:
            rows = [.model, .effort, .permissions, .session, .action(.start), .action(.otherFolder)]
            selected = 0
        case .pause:
            rows = [.model, .effort, .permissions, .action(.resume), .action(.restart), .action(.newSession), .action(.otherFolder)]
            selected = 3
        }
    }

    public var selectedRow: Row { rows[selected] }

    public mutating func move(_ delta: Int) {
        selected = ((selected + delta) % rows.count + rows.count) % rows.count
    }

    public mutating func select(_ row: Row) {
        if let index = rows.firstIndex(of: row) { selected = index }
    }

    /// Steps the selected parameter to its next or previous value, wrapping round.
    public mutating func change(_ delta: Int) {
        func step<T: CaseIterable & Equatable>(_ value: T) -> T {
            let all = Array(T.allCases)
            let index = all.firstIndex(of: value) ?? 0
            return all[((index + delta) % all.count + all.count) % all.count]
        }
        switch selectedRow {
        case .model: loadout.model = step(loadout.model)
        case .effort: loadout.effort = step(loadout.effort)
        case .permissions: loadout.permissions = step(loadout.permissions)
        case .session: loadout.session = step(loadout.session)
        case .action: break
        }
    }

    /// Return was pressed. Before a session, Return on a parameter starts it. Over a
    /// running session it only steps the value, so a session is never restarted by accident.
    public mutating func activate() -> Action? {
        if case .action(let action) = selectedRow { return action }
        if mode == .pause {
            change(1)
            return nil
        }
        return .start
    }

    /// The flags Claude is started with for an action that starts it.
    public func flags(for action: Action) -> [String] {
        switch action {
        case .restart: return loadout.flags(session: .continueLast)
        case .newSession: return loadout.flags(session: .new)
        default: return loadout.flags()
        }
    }

    /// True when this action starts a plain shell, not Claude Code.
    public func startsShell(for action: Action) -> Bool {
        action == .start && loadout.session == .shell
    }

    public var commandPreview: String {
        if mode != .pause && loadout.session == .shell { return "your login shell (no Claude)" }
        let action: Action = mode == .pause ? .restart : .start
        return (["claude"] + flags(for: action)).joined(separator: " ")
    }

    // MARK: Wording

    public func label(_ row: Row) -> String {
        switch row {
        case .model: return "MODEL"
        case .effort: return "EFFORT"
        case .permissions: return "PERMISSIONS"
        case .session: return "SESSION"
        case .action(.start): return "START"
        case .action(.back): return "BACK"
        case .action(.resume): return "RESUME"
        case .action(.restart): return "RESTART WITH THIS LOADOUT"
        case .action(.newSession): return "NEW SESSION"
        case .action(.otherFolder): return "OPEN ANOTHER FOLDER…"
        }
    }

    public func value(_ row: Row) -> String? {
        switch row {
        case .model: return loadout.model == .standard ? "DEFAULT" : loadout.model.rawValue.uppercased()
        case .effort: return loadout.effort == .standard ? "DEFAULT" : loadout.effort.rawValue.uppercased()
        case .permissions:
            switch loadout.permissions {
            case .standard: return "DEFAULT"
            case .manual: return "MANUAL"
            case .acceptEdits: return "ACCEPT EDITS"
            case .plan: return "PLAN"
            case .auto: return "AUTO"
            }
        case .session:
            switch loadout.session {
            case .new: return "NEW"
            case .continueLast: return "CONTINUE LAST"
            case .pick: return "PICK FROM LIST"
            case .shell: return "PLAIN SHELL"
            }
        case .action: return nil
        }
    }

    public func hint(_ row: Row) -> String {
        switch row {
        case .model:
            switch loadout.model {
            case .standard: return "Whatever your Claude settings say"
            case .fable: return "Most capable"
            case .opus: return "Strong all-rounder for hard work"
            case .sonnet: return "Fast and capable"
            case .haiku: return "Fastest and cheapest"
            }
        case .effort:
            switch loadout.effort {
            case .standard: return "Whatever your Claude settings say"
            case .low: return "Quick answers, least thinking"
            case .medium: return "Balanced"
            case .high: return "Thinks longer, costs more"
            case .xhigh: return "Thinks much longer"
            case .max: return "Maximum thinking, slowest"
            }
        case .permissions:
            switch loadout.permissions {
            case .standard: return "Whatever your Claude settings say"
            case .manual: return "Claude asks before each risky step"
            case .acceptEdits: return "File edits go through without asking"
            case .plan: return "Claude plans first and changes nothing"
            case .auto: return "Claude decides what needs asking"
            }
        case .session:
            switch loadout.session {
            case .new: return "Start a fresh conversation"
            case .continueLast: return "Pick up the latest conversation here"
            case .pick: return "Choose from past conversations"
            case .shell: return "No Claude: for tmux, vim, ssh and the like"
            }
        case .action(.start): return "Run Claude Code with this loadout"
        case .action(.back): return "Back to the folder list"
        case .action(.resume): return "Back to the session, nothing changed"
        case .action(.restart): return "Ends Claude and continues the same conversation"
        case .action(.newSession): return "Ends Claude and starts a fresh conversation"
        case .action(.otherFolder): return "Open a new window in a different folder"
        }
    }
}
