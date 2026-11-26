import Foundation

/// One entry in the Stash: a Claude Code command or key, presented as a weapon.
public struct Weapon: Equatable, Sendable, Identifiable {
    public enum Class: String, CaseIterable, Sendable {
        case getaway, crew, recon, heavy, hustle, keys, yours, tricks

        public var title: String { rawValue.uppercased() }
        /// Yours and Tricks are browsed but never part of the found count.
        public var counts: Bool { self != .yours && self != .tricks }
        public var blurb: String {
            switch self {
            case .getaway: return "Undo, branch off, start clean"
            case .crew: return "Helpers and background work"
            case .recon: return "Look before you leap"
            case .heavy: return "Planning, thinking and review"
            case .hustle: return "Repeat, schedule, hand off"
            case .keys: return "Shortcuts worth learning"
            case .yours: return "Your own commands and skills"
            case .tricks: return "Habits, not commands"
            }
        }
    }

    /// When the weapon does anything useful.
    public enum When: Sendable { case idle, midTurn, any }

    public enum Fire: Equatable, Sendable {
        /// Typed into Claude's prompt.
        case type(String)
        /// Sent as raw key bytes.
        case keys(String)
        /// Nothing to fire: a habit described on the card.
        case note
    }

    public let id: String
    public let name: String
    /// What the person would type or press: "/rewind", "Ctrl+B".
    public let label: String
    /// A second way in, when there is one ("Esc Esc").
    public let key: String?
    public let weaponClass: Class
    public let summary: String
    public let useWhen: String
    public let keywords: [String]
    public let when: When
    /// Needs words after it, so it is typed with a trailing space and left for the person to finish.
    public let takesWords: Bool
    /// Has a lasting effect: asks before firing, everywhere.
    public let confirm: Bool
    /// "costs tokens" or "runs in the cloud", shown as a tag.
    public let cost: String?
    /// One of the few rare cards that start face down.
    public let hidden: Bool
    /// System symbol the emblem is drawn from.
    public let symbol: String
    public let fire: Fire
    /// False when the installed Claude Code does not have this command.
    public var available = true

    public var whenText: String {
        switch when {
        case .idle: return "Works when Claude is idle"
        case .midTurn: return "Works while Claude is running something"
        case .any: return "Works any time"
        }
    }
}

/// Why the app will or will not send a weapon right now.
public enum FireDecision: Equatable, Sendable {
    case fire
    /// Held in the queue; the text says what it is waiting for.
    case queue(String)
    /// Show the two-choice confirmation first.
    case confirm
    case refuse(String)
}

/// The catalogue and every rule about it, free of drawing.
public enum Arsenal {
    public static let pinLimit = 8
    public static let starSteps = [1, 5, 20]
    public static let ranks = ["TOURIST", "RUNNER", "FIXER", "CAPTAIN", "KINGPIN OF THE TAYELET"]
    static let rankShares = [0.0, 0.2, 0.35, 0.5, 0.6]

    // MARK: Catalogue

    private static func command(_ id: String, _ name: String, _ weaponClass: Weapon.Class, _ summary: String,
                                use: String, _ keywords: [String], _ symbol: String, when: Weapon.When = .idle,
                                words: Bool = false, confirm: Bool = false, cost: String? = nil,
                                hidden: Bool = false, key: String? = nil) -> Weapon {
        Weapon(id: id, name: name, label: "/" + id, key: key, weaponClass: weaponClass, summary: summary, useWhen: use,
               keywords: keywords, when: when, takesWords: words, confirm: confirm, cost: cost, hidden: hidden,
               symbol: symbol, fire: .type("/" + id))
    }

    private static func key(_ id: String, _ name: String, _ label: String, _ bytes: String, _ weaponClass: Weapon.Class,
                            _ summary: String, use: String, _ keywords: [String], _ symbol: String,
                            when: Weapon.When = .any) -> Weapon {
        Weapon(id: id, name: name, label: label, key: nil, weaponClass: weaponClass, summary: summary, useWhen: use,
               keywords: keywords, when: when, takesWords: false, confirm: false, cost: nil, hidden: false,
               symbol: symbol, fire: .keys(bytes))
    }

    private static func trick(_ id: String, _ name: String, _ label: String, _ summary: String, use: String,
                              _ keywords: [String], _ symbol: String) -> Weapon {
        Weapon(id: id, name: name, label: label, key: nil, weaponClass: .tricks, summary: summary, useWhen: use,
               keywords: keywords, when: .any, takesWords: false, confirm: false, cost: nil, hidden: false,
               symbol: symbol, fire: .note)
    }

    static let tokens = "costs tokens"
    static let cloud = "runs in the cloud"

    /// Every built-in weapon. Checked against Claude Code 2.1.332's own command table.
    public static let catalogue: [Weapon] = [
        // Getaway
        command("rewind", "REWIND", .getaway, "Roll back the conversation, the code, or both.",
                use: "Claude went the wrong way and you want its last steps undone.",
                ["undo", "revert", "go back", "roll back", "oops", "checkpoint", "restore", "mistake"],
                "arrow.uturn.backward.circle.fill", key: "Esc Esc"),
        command("branch", "BRANCH", .getaway, "Branch the conversation at this point.",
                use: "You want to try another approach without losing this one.",
                ["alternative", "try", "split", "experiment", "what if"], "arrow.triangle.branch"),
        command("fork", "FORK", .getaway, "Copy this conversation into a background session and keep working here.",
                use: "You want a second copy of this session to chase a side idea.",
                ["copy", "duplicate", "parallel", "clone", "second session"], "arrow.triangle.pull", hidden: true),
        command("clear", "CLEAR", .getaway, "Wipe the conversation and start fresh in the same session.",
                use: "The job is done and the next one has nothing to do with it.",
                ["reset", "new", "start over", "wipe", "forget", "fresh"], "trash.fill", confirm: true),
        command("compact", "COMPACT", .getaway, "Summarise the conversation to free up context.",
                use: "The context is nearly full and you want to keep going on the same job.",
                ["summarise", "summarize", "shrink", "context full", "memory", "free space"],
                "arrow.down.right.and.arrow.up.left", confirm: true),
        command("resume", "RESUME", .getaway, "Pick a past conversation and carry on with it.",
                use: "You closed a session yesterday and want it back.",
                ["continue", "history", "previous", "old session", "yesterday"], "clock.arrow.circlepath"),
        key("key-ctrl-s", "HOLD THAT THOUGHT", "Ctrl+S", "\u{13}", .getaway,
            "Park the prompt you are typing; press again on an empty prompt to bring it back.",
            use: "You are mid-sentence and need to ask something else first.",
            ["stash", "park", "save prompt", "draft", "later"], "tray.and.arrow.down.fill"),

        // Crew
        command("subtask", "SUBTASK", .crew, "Send a helper off with your whole context; its result comes back here.",
                use: "A side job needs everything Claude already knows, and you want to keep the main thread clean.",
                ["subagent", "delegate", "helper", "side job", "parallel"], "person.fill.badge.plus",
                words: true, hidden: true),
        command("background", "GO DARK", .crew, "Send this session to the background and free the terminal.",
                use: "The job will take a while and you do not need to watch it.",
                ["detach", "bg", "run later", "leave running", "background session"], "moon.stars.fill", confirm: true),
        command("batch", "BATCH", .crew, "Plan a large change and run it in parallel across many helpers.",
                use: "The same change is needed in dozens of files.",
                ["bulk", "mass", "migrate", "refactor everywhere", "many files"], "square.stack.3d.up.fill",
                words: true, confirm: true, cost: tokens),
        command("tasks", "TASKS", .crew, "See the background commands and helpers that are running.",
                use: "You sent something to the background and want to know how it is doing.",
                ["jobs", "running", "bashes", "processes", "background"], "list.bullet.rectangle.fill", when: .any),
        command("agents", "AGENTS", .crew, "See and manage the kinds of helper Claude can call.",
                use: "You want to know which helpers exist, or add your own.",
                ["subagents", "helpers", "types", "configure"], "person.3.fill"),
        command("mcp", "MCP", .crew, "Claude Code's own manager for MCP servers: sign in, reconnect, switch one off.",
                use: "A server needs signing in, or has dropped. To add or remove servers, the app's own panel (⌘⇧S) is quicker.",
                ["servers", "tools", "connect", "sign in", "integrations", "connectors"], "server.rack"),
        key("key-ctrl-b", "BACKGROUND IT", "Ctrl+B", "\u{02}", .crew,
            "Send the running command or helper to the background so Claude keeps going.",
            use: "A build, test run or server is taking a while.",
            ["long running", "slow", "wait", "server", "detach", "stuck"], "square.stack.fill", when: .midTurn),
        key("key-ctrl-t", "TASK LIST", "Ctrl+T", "\u{14}", .crew, "Show or hide Claude's checklist for this job.",
            use: "Several things are going on and you want the list of steps.",
            ["todo", "checklist", "progress", "steps"], "checklist"),

        // Recon
        command("btw", "BY THE WAY", .recon, "Ask a side question without interrupting Claude or adding to the context.",
                use: "You want a quick answer while Claude keeps working.",
                ["side question", "quick question", "aside", "ask", "interrupt", "by the way"],
                "bubble.left.and.bubble.right.fill", when: .any, words: true, hidden: true),
        command("context", "CONTEXT", .recon, "See what is filling Claude's context window.",
                use: "The heat is climbing and you want to know why.",
                ["tokens", "memory", "full", "window", "space"], "chart.pie.fill"),
        command("recap", "RECAP", .recon, "A one-line reminder of where this session stands.",
                use: "You are back after a break and have lost the thread.",
                ["summary", "where was i", "catch up", "status", "remind"], "text.quote"),
        command("diff", "DIFF", .recon, "Review the uncommitted changes in this folder.",
                use: "Claude edited several files and you want to see what changed.",
                ["changes", "what changed", "review edits", "git", "modified"], "plus.forwardslash.minus"),
        command("usage", "USAGE", .recon, "This session's cost and how much of your limits is used.",
                use: "You want the numbers behind the dials.",
                ["cost", "limit", "quota", "spend", "money", "stats"], "gauge.with.dots.needle.67percent"),
        command("insights", "INSIGHTS", .recon, "Build a report on how you work with Claude across your sessions.",
                use: "Every few weeks, to see your habits and what to change.",
                ["report", "habits", "analysis", "patterns", "how i work"], "lightbulb.max.fill", cost: tokens),
        key("key-ctrl-o", "TRANSCRIPT", "Ctrl+O", "\u{0F}", .recon, "Open the full transcript with every tool call's detail.",
            use: "You want to see exactly what Claude ran.",
            ["details", "verbose", "log", "what did it do", "expand"], "doc.text.magnifyingglass"),
        key("key-ctrl-r", "HISTORY SEARCH", "Ctrl+R", "\u{12}", .recon, "Search the prompts you have sent before.",
            use: "You wrote a good prompt last week and want it again.",
            ["previous prompt", "find", "repeat", "again", "search"], "magnifyingglass.circle.fill"),

        // Heavy
        command("plan", "PLAN", .heavy, "Turn on plan mode: Claude plans and waits for your go before changing anything.",
                use: "The change is big enough that you want to agree the approach first.",
                ["think first", "design", "approve", "careful", "strategy"], "map.fill"),
        command("goal", "GOAL", .heavy, "Set a condition Claude checks before it stops working.",
                use: "You want Claude to keep going until the tests pass or a list is done.",
                ["until", "keep going", "done when", "autonomous", "finish"], "flag.checkered",
                words: true, hidden: true),
        command("model", "MODEL", .heavy, "Switch the model.",
                use: "The job needs more brains, or less cost.",
                ["fable", "opus", "sonnet", "haiku", "faster", "cheaper", "smarter"], "cpu.fill"),
        command("effort", "EFFORT", .heavy, "Set how hard Claude thinks.",
                use: "Answers are too shallow, or too slow.",
                ["thinking", "reasoning", "faster", "deeper", "low", "high", "max"], "dial.high.fill"),
        command("deep-research", "DEEP RESEARCH", .heavy, "Fan out web searches across many helpers and write up the findings.",
                use: "You need a sourced answer to an open question.",
                ["research", "web", "investigate", "sources", "report"], "globe.europe.africa.fill",
                words: true, confirm: true, cost: tokens),
        command("review", "REVIEW", .heavy, "Review the current changes or a pull request for bugs.",
                use: "Before you commit or merge.",
                ["code review", "bugs", "check my work", "pr", "audit"], "eye.fill", cost: tokens),
        command("security-review", "SECURITY REVIEW", .heavy, "Check the pending changes for security problems.",
                use: "The change touches logins, input handling or secrets.",
                ["vulnerabilities", "secure", "audit", "safety", "exploit"], "lock.shield.fill", cost: tokens),
        command("verify", "VERIFY", .heavy, "Run the app and check the change really works.",
                use: "Tests pass but you want to see it working.",
                ["test", "try it", "prove", "check", "run the app"], "checkmark.seal.fill", cost: tokens),
        command("advisor", "ADVISOR", .heavy, "Let Claude consult a stronger model at key moments.",
                use: "You run a faster model day to day but want a second opinion on hard calls.",
                ["second opinion", "stronger", "consult", "expert"], "graduationcap.fill", hidden: true),

        // Hustle
        command("loop", "LOOP", .hustle, "Repeat a prompt on an interval.",
                use: "You keep asking the same thing: check the build, check the deploy.",
                ["repeat", "every", "poll", "watch", "again", "interval"], "repeat.circle.fill", words: true),
        command("schedule", "SCHEDULE", .hustle, "Set up a cloud agent that runs on a schedule.",
                use: "Something should happen every morning without you.",
                ["cron", "daily", "later", "recurring", "timer", "automate"], "calendar.badge.clock",
                words: true, confirm: true, cost: cloud),
        command("autofix-pr", "AUTOFIX PR", .hustle, "Start a cloud session that fixes a failing pull request.",
                use: "Checks are red on a pull request and you would rather not babysit it.",
                ["ci", "failing", "pr", "fix build", "checks"], "wrench.and.screwdriver.fill",
                confirm: true, cost: cloud),
        command("teleport", "TELEPORT", .hustle, "Pull a cloud session into this terminal.",
                use: "You started something on the web and want to finish it here.",
                ["cloud", "bring here", "remote", "continue locally", "web"], "arrow.down.to.line.circle.fill", hidden: true),
        command("export", "EXPORT", .hustle, "Save the conversation as text.",
                use: "You want to keep or share what was said.",
                ["save", "file", "share", "transcript", "download"], "square.and.arrow.up.fill"),
        command("copy", "COPY", .hustle, "Copy Claude's last reply to the clipboard.",
                use: "You want the answer somewhere else without selecting text.",
                ["clipboard", "paste", "grab", "last answer"], "doc.on.doc.fill"),
        command("rename", "RENAME", .hustle, "Give this session a name you can find later.",
                use: "You will want to resume this one.",
                ["name", "title", "label", "find later"], "pencil.line", words: true),

        // Keys
        key("key-shift-tab", "MODE", "Shift+Tab", "\u{1B}[Z", .keys, "Cycle permission modes: ask, accept edits, plan, auto.",
            use: "Claude asks too often, or not enough.",
            ["permissions", "auto", "accept", "plan mode", "stop asking"], "arrow.triangle.2.circlepath"),
        key("key-ctrl-g", "EDITOR", "Ctrl+G", "\u{07}", .keys, "Write the prompt in your text editor.",
            use: "The prompt is long enough to deserve a real editor.",
            ["long prompt", "vim", "multi line", "write"], "square.and.pencil"),
        key("key-opt-p", "QUICK MODEL", "Option+P", "\u{1B}p", .keys, "Open the model switcher.",
            use: "You change model often.", ["model", "switch", "fast"], "bolt.horizontal.fill"),
        key("key-opt-t", "THINKING", "Option+T", "\u{1B}t", .keys, "Turn extended thinking on or off.",
            use: "This question needs more thought, or less.", ["think", "reasoning", "toggle"], "brain.head.profile"),
        key("key-opt-o", "FAST MODE", "Option+O", "\u{1B}o", .keys, "Turn fast mode on or off.",
            use: "You want quicker output for a while.", ["speed", "quick", "toggle"], "hare.fill"),

        // Tricks
        trick("trick-bang", "! SHELL", "! at the start", "Start a line with ! to run a shell command; its output lands in the conversation.",
              use: "You want Claude to see a command's output without asking it to run anything.",
              ["shell", "bash", "run", "terminal", "command"], "terminal.fill"),
        trick("trick-at", "@ FILE", "@ in a prompt", "Type @ and start a file name to point Claude at a file.",
              use: "You know which file matters.", ["file", "path", "mention", "attach"], "at"),
        trick("trick-chain", "CHAIN SKILLS", "/a /b text", "Put up to six skills at the start of one message.",
              use: "Two of your commands belong together.", ["combine", "multiple", "skills", "stack"], "link"),
    ]

    /// The catalogue plus the user's own commands.
    public static func weapons(custom: [CustomCommand]) -> [Weapon] {
        let tricks = catalogue.filter { $0.weaponClass == .tricks }
        let yours = custom.map { command in
            Weapon(id: "yours:" + command.name, name: "/" + command.name, label: "/" + command.name, key: nil,
                   weaponClass: .yours, summary: command.overview ?? "This command's file has no description.",
                   useWhen: "", keywords: command.name.split(separator: "-").map(String.init), when: .idle,
                   takesWords: command.takesWords, confirm: false, cost: nil, hidden: false, symbol: "hammer.fill",
                   fire: .type("/" + command.name))
        }
        return catalogue.filter { $0.weaponClass != .tricks } + yours + tricks
    }

    /// Names Claude Code accepts for a command besides its own.
    static let aliases = ["checkpoint": "rewind", "undo": "rewind", "bg": "background", "cost": "usage",
                          "stats": "usage", "bashes": "tasks", "code-review": "review"]

    /// The weapon a typed line fires, if any: "/rewind", "/con" (a unique start), "/btw what is…".
    public static func resolve(line: String, in weapons: [Weapon]) -> Weapon? {
        let trimmed = line.drop { $0.isWhitespace }
        guard trimmed.hasPrefix("/") else { return nil }
        var name = String(trimmed.dropFirst().prefix { !$0.isWhitespace }).lowercased()
        guard !name.isEmpty else { return nil }
        name = aliases[name] ?? name
        let typed = weapons.filter { if case .type = $0.fire { return true } else { return false } }
        if let exact = typed.first(where: { $0.label == "/" + name }) { return exact }
        let starts = typed.filter { $0.label.hasPrefix("/" + name) }
        return starts.count == 1 ? starts[0] : nil
    }

    // MARK: Search

    private static func haystack(_ weapon: Weapon) -> String {
        ([weapon.name, weapon.label, weapon.key ?? "", weapon.summary, weapon.useWhen] + weapon.keywords)
            .joined(separator: " ").lowercased()
    }

    /// Weapons matching every word of the query, best first; ties go to the ones used most.
    public static func search(_ query: String, in weapons: [Weapon], uses: [String: Int] = [:]) -> [Weapon] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let whole = words.joined(separator: " ")
        let scored: [(Weapon, Int, Int)] = weapons.enumerated().compactMap { index, weapon in
            let text = haystack(weapon)
            guard words.allSatisfy(text.contains) else { return nil }
            let name = weapon.name.lowercased(), label = weapon.label.lowercased()
            var score = 1
            if weapon.keywords.contains(where: { $0 == whole || $0.hasPrefix(whole) }) { score = 2 }
            if name.hasPrefix(whole) || label.hasPrefix("/" + whole) || label.hasPrefix(whole) { score = 3 }
            return (weapon, score * 1000 + min(999, uses[weapon.id] ?? 0), index)
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.map(\.0)
    }

    /// For a query that matched nothing: up to three weapons whose names or keywords look most like it.
    public static func nearest(_ query: String, in weapons: [Weapon]) -> [Weapon] {
        func pairs(_ text: String) -> Set<String> {
            let letters = Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
            guard letters.count > 1 else { return [] }
            return Set((0..<(letters.count - 1)).map { String(letters[$0...($0 + 1)]) })
        }
        let wanted = pairs(query)
        guard !wanted.isEmpty else { return [] }
        let scored = weapons.enumerated().map { index, weapon -> (Weapon, Int, Int) in
            let best = ([weapon.name, weapon.label] + weapon.keywords).map { wanted.intersection(pairs($0)).count }.max() ?? 0
            return (weapon, best, index)
        }
        return scored.filter { $0.1 > 0 }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.prefix(3).map(\.0)
    }

    // MARK: Firing

    /// What to do with a fire request. `busy` is Claude mid-turn; `promptEmpty` is the tracked input line.
    public static func decide(_ weapon: Weapon, busy: Bool, promptEmpty: Bool, confirmed: Bool) -> FireDecision {
        guard weapon.available else { return .refuse("Not in your Claude Code version") }
        switch weapon.fire {
        case .note:
            return .refuse("A habit, not a command: nothing to fire")
        case .keys:
            if weapon.when == .midTurn && !busy { return .refuse("Works while Claude is running something") }
            return .fire
        case .type:
            if weapon.confirm {
                if busy { return .refuse("Wait until Claude is idle") }
                if !promptEmpty { return .refuse("Your prompt has text: send it or clear it first") }
                return confirmed ? .fire : .confirm
            }
            if !promptEmpty { return .queue("waiting for an empty prompt") }
            if busy && weapon.when == .idle { return .queue("when Claude is idle") }
            return .fire
        }
    }

    /// The text typed for a weapon: words-needed ones end in a space and get no Return.
    public static func typedText(_ weapon: Weapon) -> (text: String, pressReturn: Bool)? {
        guard case .type(let text) = weapon.fire else { return nil }
        return weapon.takesWords ? (text + " ", false) : (text, true)
    }

    /// One untried weapon to feature today; the same one all day.
    public static func weaponOfTheDay(in weapons: [Weapon], progress: ArsenalProgress, day: Int) -> Weapon? {
        let untried = weapons.filter { $0.weaponClass.counts && $0.available && !$0.confirm && !progress.isFound($0) }
        guard !untried.isEmpty else { return nil }
        return untried[((day % untried.count) + untried.count) % untried.count]
    }
}

/// What the person has found and pinned, and which tips they have seen. Shared by every window.
public struct ArsenalProgress: Codable, Equatable, Sendable {
    public struct RecentTip: Codable, Equatable, Sendable {
        public var weaponID: String
        public var text: String
        public var at: Date
        public init(weaponID: String, text: String, at: Date) {
            self.weaponID = weaponID
            self.text = text
            self.at = at
        }
    }
    public enum PinResult: Equatable, Sendable { case pinned, unpinned, full }

    public static let recentTipLimit = 10

    public var uses: [String: Int] = [:]
    /// Marked "I already use this".
    public var marked: Set<String> = []
    /// Cards opened and read; counts as found for weapons that confirm or cost.
    public var read: Set<String> = []
    /// Hidden cards turned face up.
    public var revealed: Set<String> = []
    public var pins: [String] = []
    public var tipShown: [String: Int] = [:]
    public var muted: Set<String> = []
    public var lastTeachingTip: Date?
    public var bestRank = 0
    public var sessions = 0
    public var firstSession: Date?
    public var lastInsights: Date?
    public var recentTips: [RecentTip] = []
    /// A weapon the person asked to be tipped about in their next session.
    public var tipNext: String?
    public var tipsAccepted = 0
    /// Achievements already celebrated, by id.
    public var celebrated: Set<String> = []
    /// The highest level already celebrated.
    public var celebratedLevel = 1

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uses = try c.decodeIfPresent([String: Int].self, forKey: .uses) ?? [:]
        marked = try c.decodeIfPresent(Set<String>.self, forKey: .marked) ?? []
        read = try c.decodeIfPresent(Set<String>.self, forKey: .read) ?? []
        revealed = try c.decodeIfPresent(Set<String>.self, forKey: .revealed) ?? []
        pins = try c.decodeIfPresent([String].self, forKey: .pins) ?? []
        tipShown = try c.decodeIfPresent([String: Int].self, forKey: .tipShown) ?? [:]
        muted = try c.decodeIfPresent(Set<String>.self, forKey: .muted) ?? []
        lastTeachingTip = try c.decodeIfPresent(Date.self, forKey: .lastTeachingTip)
        bestRank = try c.decodeIfPresent(Int.self, forKey: .bestRank) ?? 0
        sessions = try c.decodeIfPresent(Int.self, forKey: .sessions) ?? 0
        firstSession = try c.decodeIfPresent(Date.self, forKey: .firstSession)
        lastInsights = try c.decodeIfPresent(Date.self, forKey: .lastInsights)
        recentTips = try c.decodeIfPresent([RecentTip].self, forKey: .recentTips) ?? []
        tipNext = try c.decodeIfPresent(String.self, forKey: .tipNext)
        tipsAccepted = try c.decodeIfPresent(Int.self, forKey: .tipsAccepted) ?? 0
        celebrated = try c.decodeIfPresent(Set<String>.self, forKey: .celebrated) ?? []
        celebratedLevel = try c.decodeIfPresent(Int.self, forKey: .celebratedLevel) ?? 1
    }

    public func useCount(_ id: String) -> Int { uses[id] ?? 0 }

    public func isFound(_ weapon: Weapon) -> Bool {
        if useCount(weapon.id) > 0 || marked.contains(weapon.id) { return true }
        // Reading the card is enough for weapons that are destructive or cost money,
        // so the count never rewards firing them.
        return (weapon.confirm || weapon.cost != nil) && read.contains(weapon.id)
    }

    public func stars(_ id: String) -> Int {
        Arsenal.starSteps.filter { useCount(id) >= $0 }.count
    }

    /// Found and total over the weapons that count: available, and not Yours or Tricks.
    public func count(in weapons: [Weapon]) -> (found: Int, total: Int) {
        let counted = weapons.filter { $0.weaponClass.counts && $0.available }
        return (counted.filter(isFound).count, counted.count)
    }

    public func count(in weapons: [Weapon], of weaponClass: Weapon.Class) -> (found: Int, total: Int) {
        let inClass = weapons.filter { $0.weaponClass == weaponClass && $0.available }
        return (inClass.filter(isFound).count, inClass.count)
    }

    /// Index into `Arsenal.ranks`. A rank once reached is kept when the catalogue grows.
    public func rank(in weapons: [Weapon]) -> Int {
        let (found, total) = count(in: weapons)
        guard total > 0 else { return bestRank }
        let share = Double(found) / Double(total)
        let earned = Arsenal.rankShares.lastIndex { share + 0.0001 >= $0 } ?? 0
        return max(bestRank, earned)
    }

    /// Records one use. Returns true when it was the first.
    @discardableResult
    public mutating func recordUse(_ id: String, in weapons: [Weapon]) -> Bool {
        let first = useCount(id) == 0
        uses[id, default: 0] += 1
        revealed.insert(id)
        bestRank = rank(in: weapons)
        return first
    }

    public mutating func markRead(_ id: String, in weapons: [Weapon]) {
        read.insert(id)
        bestRank = rank(in: weapons)
    }

    public mutating func toggleMarked(_ id: String, in weapons: [Weapon]) {
        if marked.contains(id) { marked.remove(id) } else { marked.insert(id); revealed.insert(id) }
        bestRank = max(bestRank, rank(in: weapons))
    }

    public mutating func togglePin(_ id: String) -> PinResult {
        if let index = pins.firstIndex(of: id) {
            pins.remove(at: index)
            return .unpinned
        }
        guard pins.count < Arsenal.pinLimit else { return .full }
        pins.append(id)
        return .pinned
    }

    public mutating func remember(tip weaponID: String, text: String, at: Date) {
        recentTips.insert(RecentTip(weaponID: weaponID, text: text, at: at), at: 0)
        if recentTips.count > Self.recentTipLimit { recentTips.removeLast(recentTips.count - Self.recentTipLimit) }
    }

    public mutating func sessionStarted(at now: Date) {
        sessions += 1
        if firstSession == nil { firstSession = now }
    }

    /// Experience points, worked out from what has been found and used; nothing extra is stored.
    /// 40 for each weapon found, 5 for each use up to twenty per weapon, 30 for each star, 15 for each tip taken.
    public func xp(in weapons: [Weapon]) -> Int {
        var total = tipsAccepted * 15
        for weapon in weapons where weapon.available && weapon.fire != .note {
            if isFound(weapon) { total += 40 }
            total += min(20, useCount(weapon.id)) * 5 + stars(weapon.id) * 30
        }
        return total
    }

    /// The /insights nudge: after ten sessions over at least two weeks, then monthly.
    public func insightsDue(now: Date) -> Bool {
        guard sessions >= 10, let first = firstSession, now.timeIntervalSince(first) >= 14 * 86400 else { return false }
        if let last = lastInsights { return now.timeIntervalSince(last) >= 30 * 86400 }
        return true
    }
}

// MARK: Levels and achievements

public struct LevelInfo: Equatable, Sendable {
    public var level: Int
    /// Points earned inside this level, and how many the level takes.
    public var into: Int
    public var needed: Int
    public var fraction: Double { needed > 0 ? Double(into) / Double(needed) : 0 }
}

extension Arsenal {
    /// Level 1 takes 100 points; each level after takes 50 more than the last.
    public static func level(xp: Int) -> LevelInfo {
        var level = 1, left = max(0, xp), needed = 100
        while left >= needed {
            left -= needed
            level += 1
            needed += 50
        }
        return LevelInfo(level: level, into: left, needed: needed)
    }
}

public enum Achievement: String, CaseIterable, Sendable {
    case firstShot, collector, halfway, sharpshooter, tipTaker, getaway, crew, recon, heavy, hustle, keys

    private var weaponClass: Weapon.Class? { Weapon.Class(rawValue: rawValue) }

    public var title: String {
        switch self {
        case .firstShot: return "FIRST SHOT"
        case .collector: return "COLLECTOR"
        case .halfway: return "HALFWAY TO JAFFA"
        case .sharpshooter: return "SHARPSHOOTER"
        case .tipTaker: return "GOOD LISTENER"
        case .getaway: return "CLEAN GETAWAY"
        case .crew: return "CREW BOSS"
        case .recon: return "EYES EVERYWHERE"
        case .heavy: return "HEAVY HITTER"
        case .hustle: return "SIDE HUSTLER"
        case .keys: return "KEYMASTER"
        }
    }

    public var detail: String {
        switch self {
        case .firstShot: return "Found your first weapon"
        case .collector: return "Found ten weapons"
        case .halfway: return "Found half the Stash"
        case .sharpshooter: return "Three stars on one weapon"
        case .tipTaker: return "Took three tip-offs"
        default: return "Found every \(weaponClass?.title.capitalized ?? "") weapon"
        }
    }

    public var symbol: String {
        switch self {
        case .firstShot: return "scope"
        case .collector: return "shippingbox.fill"
        case .halfway: return "flag.fill"
        case .sharpshooter: return "star.circle.fill"
        case .tipTaker: return "ear.fill"
        default: return "rosette"
        }
    }

    public func earned(_ progress: ArsenalProgress, in weapons: [Weapon]) -> Bool {
        let count = progress.count(in: weapons)
        switch self {
        case .firstShot: return count.found >= 1
        case .collector: return count.found >= 10
        case .halfway: return count.total > 0 && count.found * 2 >= count.total
        case .sharpshooter: return weapons.contains { progress.stars($0.id) >= 3 }
        case .tipTaker: return progress.tipsAccepted >= 3
        default:
            guard let weaponClass else { return false }
            let inClass = progress.count(in: weapons, of: weaponClass)
            return inClass.total > 0 && inClass.found == inClass.total
        }
    }

    /// Achievements earned and not yet celebrated.
    public static func pending(_ progress: ArsenalProgress, in weapons: [Weapon]) -> [Achievement] {
        allCases.filter { !progress.celebrated.contains($0.rawValue) && $0.earned(progress, in: weapons) }
    }
}

// MARK: Tip-offs

/// What the session looks like right now, as far as tips care.
public struct TipSignals: Equatable, Sendable {
    /// Heat markers lit, 0...5 (one per 20% of context).
    public var heat = 0
    public var returnedFromAway = false
    public var midConversation = false
    /// How long the current shell command has been running; 0 when none is.
    public var shellSeconds: TimeInterval = 0
    public var promptUndo = false
    public var promptAside = false
    /// Files edited in the turn that just ended.
    public var editedThisTurn = 0
    public var helpersOut = 0
    /// How many times in a row the same long prompt has been sent.
    public var samePromptRun = 0

    public init() {}

    public static func isUndo(_ prompt: String) -> Bool {
        let text = prompt.lowercased().drop { $0.isWhitespace }
        return ["undo", "revert", "go back", "roll back"].contains { text.hasPrefix($0) }
    }

    public static func isAside(_ prompt: String) -> Bool {
        let text = prompt.lowercased().drop { $0.isWhitespace }
        return ["quick question", "by the way", "side question", "btw "].contains { text.hasPrefix($0) }
    }
}

/// Counts how often the same long prompt is sent in a row.
public struct PromptRun: Equatable, Sendable {
    public static let minimumLength = 20
    private var last = ""
    public private(set) var count = 0

    public init() {}

    public mutating func add(_ prompt: String) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= Self.minimumLength, !text.hasPrefix("/") else {
            last = ""
            count = 0
            return
        }
        count = text == last ? count + 1 : 1
        last = text
    }
}

public enum TipRule: String, CaseIterable, Sendable {
    // In priority order: state tips first.
    case compact, recap, background, context, rewind, diff, tasks, btw, loop

    public enum Kind: Sendable { case state, teaching }
    public enum Action: Sendable { case fire, review, none }

    public var kind: Kind {
        switch self {
        case .compact, .recap, .background: return .state
        default: return .teaching
        }
    }

    public var priority: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    public var weaponID: String {
        switch self {
        case .compact: return "compact"
        case .recap: return "recap"
        case .background: return "key-ctrl-b"
        case .context: return "context"
        case .rewind: return "rewind"
        case .diff: return "diff"
        case .tasks: return "key-ctrl-t"
        case .btw: return "btw"
        case .loop: return "loop"
        }
    }

    public var text: String {
        switch self {
        case .compact: return "Context 80% full. COMPACT frees it."
        case .recap: return "Back after a break? RECAP says where things stand."
        case .background: return "Still running. Ctrl+B sends it to the background."
        case .context: return "Context 60% full. CONTEXT shows what fills it."
        case .rewind: return "REWIND (Esc Esc) rolls back the chat and the code."
        case .diff: return "Several files changed. DIFF shows what."
        case .tasks: return "Helpers are out. Ctrl+T shows the task list."
        case .btw: return "Side question? Start your line with /btw."
        case .loop: return "Asking the same thing again? LOOP repeats it for you."
        }
    }

    /// What ⌘⏎ does on this tip.
    public var action: Action {
        switch self {
        case .compact: return .review
        case .btw, .loop: return .none
        default: return .fire
        }
    }

    public func matches(_ s: TipSignals) -> Bool {
        switch self {
        case .compact: return s.heat >= 4
        case .recap: return s.returnedFromAway && s.midConversation
        case .background: return s.shellSeconds >= 30
        case .context: return s.heat == 3
        case .rewind: return s.promptUndo
        case .diff: return s.editedThisTurn >= 5
        case .tasks: return s.helpersOut >= 3
        case .btw: return s.promptAside
        case .loop: return s.samePromptRun >= 3
        }
    }
}

/// Chooses which tip, if any, to show. One per session window; the lifetime limits live in the progress.
public struct TipEngine: Equatable, Sendable {
    public static let teachingGap: TimeInterval = 600
    public static let teachingShowings = 3
    public static let usesThatEndTeaching = 2

    /// Rules already shown or dismissed in this session.
    public private(set) var seenThisSession: Set<TipRule> = []

    public init() {}

    public func eligible(_ rule: TipRule, progress: ArsenalProgress, now: Date) -> Bool {
        if seenThisSession.contains(rule) || progress.muted.contains(rule.weaponID) { return false }
        guard rule.kind == .teaching else { return true }
        if progress.tipShown[rule.rawValue, default: 0] >= Self.teachingShowings { return false }
        if progress.useCount(rule.weaponID) >= Self.usesThatEndTeaching || progress.marked.contains(rule.weaponID) { return false }
        if let last = progress.lastTeachingTip, now.timeIntervalSince(last) < Self.teachingGap { return false }
        return true
    }

    /// The highest-priority rule that matches and may be shown now.
    public func next(_ signals: TipSignals, progress: ArsenalProgress, now: Date) -> TipRule? {
        TipRule.allCases.first { $0.matches(signals) && eligible($0, progress: progress, now: now) }
    }

    /// Call when a tip leaves the screen. A tip the person dismissed does not count as shown.
    public mutating func left(_ rule: TipRule, dismissed: Bool, progress: inout ArsenalProgress, now: Date) {
        seenThisSession.insert(rule)
        guard !dismissed else { return }
        if rule.kind == .teaching {
            progress.tipShown[rule.rawValue, default: 0] += 1
            progress.lastTeachingTip = now
        }
    }
}

// MARK: Input line

/// Follows what the person has typed at Claude's prompt, from the bytes the terminal sends.
/// It lives in memory only. It is a best guess: history recall and paste are seen only in part.
public struct InputLine: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        /// Return was pressed with this text on the line.
        case submitted(String)
        /// A shortcut the catalogue knows, by weapon id.
        case key(String)
    }

    private enum State: Equatable, Sendable {
        case ground, escape, csi(String), ss3, paste, pasteEnd(String)
        /// Inside a string reply from the terminal (a colour or version answer), up to its terminator.
        case string, stringEscape
        /// Raw bytes that follow an old-style mouse report.
        case skip(Int)
    }

    public private(set) var text = ""
    /// An arrow key may have recalled an earlier prompt, so the line may hold text we cannot see.
    public private(set) var recalled = false
    private var state = State.ground
    private var loneEscape = false

    static let controlKeys: [UInt32: String] = [0x02: "key-ctrl-b", 0x14: "key-ctrl-t", 0x0F: "key-ctrl-o",
                                                0x12: "key-ctrl-r", 0x07: "key-ctrl-g", 0x13: "key-ctrl-s"]
    static let metaKeys: [Character: String] = ["p": "key-opt-p", "t": "key-opt-t", "o": "key-opt-o"]

    public init() {}

    public var isEmpty: Bool { !recalled && text.allSatisfy(\.isWhitespace) }

    public mutating func clear() {
        text = ""
        recalled = false
    }

    public mutating func feed(_ bytes: [UInt8]) -> [Event] {
        var events: [Event] = []
        for scalar in String(decoding: bytes, as: UTF8.self).unicodeScalars {
            step(scalar, into: &events)
        }
        // An Escape with nothing after it in the same burst was the Esc key itself.
        if state == .escape {
            state = .ground
            if loneEscape {
                loneEscape = false
                if isEmpty { events.append(.key("rewind")) } else { clear() }
            } else {
                loneEscape = true
            }
        }
        return events
    }

    private mutating func step(_ scalar: Unicode.Scalar, into events: inout [Event]) {
        let value = scalar.value
        switch state {
        case .ground:
            if value != 0x1B { loneEscape = false }
            switch value {
            case 0x1B: state = .escape
            case 0x0D:
                let line = text
                let hadText = !isEmpty
                clear()
                if hadText && !line.allSatisfy(\.isWhitespace) { events.append(.submitted(line)) }
            case 0x0A: text.append("\n")
            case 0x7F, 0x08: if !text.isEmpty { text.removeLast() }
            case 0x15, 0x03: clear()
            case 0x17:
                while text.last?.isWhitespace == true { text.removeLast() }
                while let last = text.last, !last.isWhitespace { text.removeLast() }
            default:
                if let key = Self.controlKeys[value] {
                    events.append(.key(key))
                    // Ctrl+S parks the prompt, so the line is empty afterwards.
                    if value == 0x13 { clear() }
                } else if value >= 0x20 {
                    text.unicodeScalars.append(scalar)
                }
            }
        case .escape:
            state = .ground
            switch Character(scalar) {
            case "[": state = .csi("")
            case "O": state = .ss3
            // The terminal answering a query from Claude (OSC, DCS, APC, PM, SOS): not typing.
            case "]", "P", "_", "^", "X": state = .string
            case "\r": text.append("\n")
            default:
                if let key = Self.metaKeys[Character(scalar)] { events.append(.key(key)) }
            }
        case .ss3:
            state = .ground
            if scalar == "A" || scalar == "B" { recalled = true }
        case .csi(let soFar):
            guard value >= 0x40 && value <= 0x7E else {
                state = .csi(soFar + String(scalar))
                return
            }
            state = .ground
            let sequence = soFar + String(scalar)
            switch sequence {
            case "Z": events.append(.key("key-shift-tab"))
            case "M": state = .skip(3)
            case "200~": state = .paste
            case "A", "B": recalled = true
            default: break
            }
        case .string:
            if value == 0x07 { state = .ground } else if value == 0x1B { state = .stringEscape }
        case .stringEscape:
            state = scalar == "\\" ? .ground : .string
        case .skip(let left):
            state = left > 1 ? .skip(left - 1) : .ground
        case .paste:
            if value == 0x1B { state = .pasteEnd("") } else { text.unicodeScalars.append(scalar) }
        case .pasteEnd(let soFar):
            let sequence = soFar + String(scalar)
            if sequence == "[201~" {
                state = .ground
            } else if "[201~".hasPrefix(sequence) {
                state = .pasteEnd(sequence)
            } else {
                state = .paste
            }
        }
    }
}
