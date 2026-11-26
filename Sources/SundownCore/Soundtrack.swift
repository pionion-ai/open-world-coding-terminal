import Foundation

/// What got done while one song was playing, added up over every time it has played.
public struct TrackStats: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    public var artist: String?
    public var seconds: TimeInterval = 0
    public var costUSD: Double = 0
    public var outputTokens: Int = 0
    public var linesAdded: Int = 0
    public var linesRemoved: Int = 0
    public var toolCalls: Int = 0
    public var turns: Int = 0
    /// Slash commands and shortcuts fired.
    public var moves: Int = 0
    public var lastPlayed: Date

    public var id: String { Soundtrack.key(title: title, artist: artist) }

    /// Lines written per minute of play, for songs heard for at least a minute.
    public var linesPerMinute: Double? {
        seconds >= 60 ? Double(linesAdded) / (seconds / 60) : nil
    }
}

/// Per-song work stats: the radio's answer to "what do I ship to?".
public struct Soundtrack: Codable, Equatable, Sendable {
    public enum Metric: Sendable { case lines, cost, time }
    public static let limit = 300

    public private(set) var tracks: [String: TrackStats] = [:]

    public init() {}

    public static func key(title: String, artist: String?) -> String {
        (title + "\u{1F}" + (artist ?? "")).lowercased()
    }

    public func stats(title: String, artist: String?) -> TrackStats? {
        tracks[Self.key(title: title, artist: artist)]
    }

    /// Adds to the song's totals. Songs beyond the limit drop out, least recently played first.
    public mutating func credit(title: String, artist: String?, now: Date, _ change: (inout TrackStats) -> Void) {
        guard !title.isEmpty else { return }
        let key = Self.key(title: title, artist: artist)
        var stats = tracks[key] ?? TrackStats(title: title, artist: artist, lastPlayed: now)
        change(&stats)
        stats.lastPlayed = now
        tracks[key] = stats
        if tracks.count > Self.limit, let oldest = tracks.values.min(by: { $0.lastPlayed < $1.lastPlayed }) {
            tracks[oldest.id] = nil
        }
    }

    private func value(_ stats: TrackStats, _ metric: Metric) -> Double {
        switch metric {
        case .lines: return Double(stats.linesAdded)
        case .cost: return stats.costUSD
        case .time: return stats.seconds
        }
    }

    /// The top songs by a measure, leaving out songs with nothing on it.
    public func chart(by metric: Metric, limit: Int) -> [TrackStats] {
        Array(tracks.values.filter { value($0, metric) > 0 }
            .sorted { value($0, metric) != value($1, metric) ? value($0, metric) > value($1, metric) : $0.id < $1.id }
            .prefix(limit))
    }

    /// A title a song has earned, if any: the one you write most to, spend most on, or play longest.
    public func award(for stats: TrackStats) -> String? {
        if chart(by: .lines, limit: 1).first?.id == stats.id { return "Your coding anthem" }
        if chart(by: .cost, limit: 1).first?.id == stats.id { return "Your priciest track" }
        if chart(by: .time, limit: 1).first?.id == stats.id, stats.seconds >= 600 { return "Your long player" }
        return nil
    }

    /// Short figures for small spaces: 950, 1.2k, 34k, 1.2M.
    public static func compact(_ number: Int) -> String {
        switch number {
        case ..<1000: return "\(number)"
        case ..<10_000: return String(format: "%.1fk", Double(number) / 1000)
        case ..<1_000_000: return "\(number / 1000)k"
        default: return String(format: "%.1fM", Double(number) / 1_000_000)
        }
    }
}
