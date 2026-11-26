import Foundation

public struct Blip: Equatable, Identifiable, Sendable {
    public let id: Int
    public let kind: ToolKind
    public let at: Date
    /// Position on the radar dial, in radians.
    public let angle: Double
    /// Distance from the dial's centre, 0...1.
    public let radius: Double
}

public struct TurnSummary: Equatable, Sendable {
    public var seconds: TimeInterval
    public var toolCalls: Int
    public var costUSD: Double?
}

/// Everything the HUD shows, derived purely from the events Claude Code sends.
public struct SessionState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case noSignal, idle, working, waitingOnUser }
    /// What Claude is doing, in the terms the mascot acts out.
    public enum Activity: Equatable, Sendable { case noSignal, idle, thinking, tool(ToolKind), waiting }

    public static let blipLifetime: TimeInterval = 20
    public static let heatMarkers = 5
    /// Turns shorter than this finish quietly, with no Job Done banner.
    public static let bannerMinimumSeconds: TimeInterval = 30

    public private(set) var phase: Phase = .noSignal
    public private(set) var job: String = "NO SIGNAL"
    public private(set) var heat: Int = 0
    public private(set) var costUSD: Double?
    public private(set) var model: String?
    public private(set) var fiveHour: UsageLimit?
    public private(set) var week: UsageLimit?
    /// When Claude last reported the usage limits. It only does so as it replies, so they can be old.
    public private(set) var limitsAt: Date?
    private var currentTool: ToolKind?

    public var activity: Activity {
        switch phase {
        case .noSignal: return .noSignal
        case .idle: return .idle
        case .waitingOnUser: return .waiting
        case .working: return currentTool.map(Activity.tool) ?? .thinking
        }
    }
    public private(set) var blips: [Blip] = []
    public private(set) var lastTurn: TurnSummary?
    /// Goes up by one each time a long turn finishes; the banner shows on change.
    public private(set) var bannerID: Int = 0

    private var turnStart: Date?
    private var turnStartCost: Double?
    private var turnTools = 0
    private var nextBlipID = 0

    public init() {}

    public mutating func apply(_ event: SessionEvent, now: Date) {
        switch event {
        case .sessionStart:
            phase = .idle
            job = "IDLE"

        case .localCommand:
            // The command ran inside Claude Code; nothing is in flight unless a turn already was.
            if phase != .working {
                phase = .idle
                job = "IDLE"
            }

        case .promptSubmitted:
            phase = .working
            currentTool = nil
            job = "THINKING"
            turnStart = now
            turnStartCost = costUSD
            turnTools = 0

        case .toolStarted(let kind, let name, let target):
            phase = .working
            currentTool = kind
            turnTools += 1
            let detail = target ?? (kind == .other ? name : nil)
            job = detail.map { "\(Self.verb(kind))  \($0)" } ?? Self.verb(kind)
            addBlip(kind, now: now)

        case .toolFinished, .agentFinished:
            // A tool or a helper finishing means "back to thinking" only inside a turn. A background
            // helper or command can finish after the turn has ended, and Claude is then simply idle:
            // nothing follows to say so, and the strip would sit on THINKING for good.
            guard phase == .working || phase == .waitingOnUser else { return }
            phase = .working
            currentTool = nil
            job = "THINKING"

        case .handedBack:
            // Claude is answering something handed to it. Mid-turn this changes nothing about the
            // turn; from idle it is a turn of its own, and a "turn finished" will follow.
            if phase != .working {
                turnStart = now
                turnStartCost = costUSD
                turnTools = 0
            }
            phase = .working
            currentTool = nil
            job = "THINKING"

        case .needsAttention(let message):
            phase = .waitingOnUser
            job = message.isEmpty ? "YOUR MOVE" : "YOUR MOVE  \(message)"

        case .turnFailed:
            // No banner: the wipeout card covers a failed turn.
            phase = .idle
            job = "IDLE"
            turnStart = nil

        case .turnFinished:
            phase = .idle
            job = "IDLE"
            guard let start = turnStart else { return }
            var cost: Double?
            if let end = costUSD { cost = max(0, end - (turnStartCost ?? 0)) }
            let seconds = now.timeIntervalSince(start)
            lastTurn = TurnSummary(seconds: seconds, toolCalls: turnTools, costUSD: cost)
            if seconds >= Self.bannerMinimumSeconds { bannerID += 1 }
            turnStart = nil

        case .status(let snapshot):
            if let model = snapshot.model { self.model = model }
            if let cost = snapshot.costUSD { costUSD = cost }
            if let limit = snapshot.fiveHour { fiveHour = limit }
            if let limit = snapshot.week { week = limit }
            if snapshot.fiveHour != nil || snapshot.week != nil { limitsAt = now }
            if let fraction = snapshot.contextFraction {
                heat = min(Self.heatMarkers, Int(fraction * Double(Self.heatMarkers) + 0.0001))
            }
        }
    }

    /// Drops radar blips older than `blipLifetime`.
    public mutating func prune(now: Date) {
        blips.removeAll { now.timeIntervalSince($0.at) >= Self.blipLifetime }
    }

    private mutating func addBlip(_ kind: ToolKind, now: Date) {
        // Golden-angle spacing spreads successive blips evenly round the dial.
        let n = Double(nextBlipID)
        let angle = (n * 2.399963).truncatingRemainder(dividingBy: 2 * .pi)
        let radius = 0.35 + 0.5 * (n * 0.618034).truncatingRemainder(dividingBy: 1)
        blips.append(Blip(id: nextBlipID, kind: kind, at: now, angle: angle, radius: radius))
        nextBlipID += 1
    }

    static func verb(_ kind: ToolKind) -> String {
        switch kind {
        case .read: return "READING"
        case .edit: return "EDITING"
        case .shell: return "RUNNING"
        case .web: return "BROWSING"
        case .agent: return "DISPATCHING"
        case .other: return "WORKING"
        }
    }
}
