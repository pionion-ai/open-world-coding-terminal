import Foundation

/// The music apps Sundown's radio can drive. Both are controlled with AppleScript,
/// so no account, API key or network access is involved.
public enum RadioPlayer: String, Codable, CaseIterable, Sendable {
    case spotify, music

    public var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    public var title: String { self == .spotify ? "SPOTIFY" : "APPLE MUSIC" }
}

/// One preset on the dial: a Spotify URI, or the name of an Apple Music playlist.
public struct RadioStation: Codable, Equatable, Sendable {
    public var name: String
    public var target: String

    public init(name: String, target: String) {
        self.name = name
        self.target = target
    }

    private static let kinds: Set<String> = ["playlist", "album", "artist", "track", "show", "episode"]

    /// Turns a Spotify share link or URI into a `spotify:kind:id` URI, or nil if it is not one.
    /// Only plain alphanumeric ids are accepted, so the result is safe to place in a script.
    public static func spotifyURI(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var kind: Substring?, id: Substring?
        if trimmed.hasPrefix("spotify:") {
            let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            kind = parts[1]; id = parts[2]
        } else if let url = URLComponents(string: trimmed), url.host == "open.spotify.com" {
            let parts = url.path.split(separator: "/")
            // Links may carry a locale segment first, e.g. /intl-de/album/<id>.
            guard let at = parts.firstIndex(where: { kinds.contains(String($0)) }), parts.count == at + 2 else { return nil }
            kind = parts[at]; id = parts[at + 1]
        }
        guard let kind, let id, kinds.contains(String(kind)), !id.isEmpty,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return "spotify:\(kind):\(id)"
    }
}

public struct NowPlaying: Equatable, Sendable {
    public enum State: String, Sendable { case off, stopped, paused, playing }
    public var state: State
    public var track: String?
    public var artist: String?

    public init(state: State, track: String? = nil, artist: String? = nil) {
        self.state = state
        self.track = track
        self.artist = artist
    }

    /// "Track — Artist", or nil when nothing is loaded.
    public var line: String? {
        guard let track, !track.isEmpty else { return nil }
        if let artist, !artist.isEmpty { return "\(track) — \(artist)" }
        return track
    }

    /// Parses the output of `RadioScript.status`: state, track and artist on separate lines.
    public static func parse(_ output: String) -> NowPlaying {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let state = lines.first.flatMap(State.init(rawValue:)) else { return NowPlaying(state: .off) }
        guard state == .playing || state == .paused else { return NowPlaying(state: state) }
        func field(_ index: Int) -> String? { lines.count > index && !lines[index].isEmpty ? lines[index] : nil }
        return NowPlaying(state: state, track: field(1), artist: field(2))
    }
}

/// AppleScript source for each thing the radio does.
public enum RadioScript {
    public enum Transport: Sendable { case toggle, next, previous, pause }

    static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func tell(_ player: RadioPlayer, _ body: String) -> String {
        "tell application id \(quote(player.bundleID))\n\(body)\nend tell"
    }

    /// Reports what is playing without ever launching the player.
    public static func status(_ player: RadioPlayer) -> String {
        """
        if application id \(quote(player.bundleID)) is running then
        \(tell(player, """
            set s to player state
            if s is playing then
                set t to "playing"
            else if s is paused then
                set t to "paused"
            else
                return "stopped"
            end if
            try
                return t & linefeed & (name of current track) & linefeed & (artist of current track)
            on error
                return t
            end try
        """))
        else
            return "off"
        end if
        """
    }

    public static func transport(_ action: Transport, on player: RadioPlayer) -> String {
        switch action {
        case .toggle: return tell(player, "playpause")
        case .next: return tell(player, "next track")
        case .previous: return tell(player, "previous track")
        case .pause: return tell(player, "pause")
        }
    }

    /// Moves the playhead by `seconds` (negative goes back, never before the start) and,
    /// when `resume` is set, starts playing again: the end of a scratch.
    public static func scratch(by seconds: Double, resume: Bool, on player: RadioPlayer) -> String {
        tell(player, """
            set p to (player position) + (\(String(format: "%.2f", seconds)))
            if p < 0 then set p to 0
            set player position to p
            \(resume ? "play" : "")
        """)
    }

    public static func play(_ station: RadioStation, on player: RadioPlayer) -> String {
        switch player {
        case .spotify: return tell(player, "play track \(quote(station.target))")
        case .music: return tell(player, "play playlist \(quote(station.target))")
        }
    }

    /// Lists the user's Apple Music playlists, one per line.
    public static let musicPlaylists = """
        tell application id "com.apple.Music"
            set AppleScript's text item delimiters to linefeed
            return (name of every user playlist) as text
        end tell
        """

    public static func parsePlaylists(_ output: String) -> [String] {
        var seen = Set<String>()
        return output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// The arithmetic of dragging the record round.
public enum Scratch {
    /// How far one full turn of the record moves the track.
    public static let secondsPerTurn = 6.0

    /// The angle of a point round a centre, in radians, clockwise on screen (y downward).
    public static func angle(x: Double, y: Double, centreX: Double, centreY: Double) -> Double {
        atan2(y - centreY, x - centreX)
    }

    /// The smallest turn that takes one angle to another: never more than half a turn either way,
    /// so crossing the 180° line does not read as a full spin backwards.
    public static func turn(from: Double, to: Double) -> Double {
        var delta = (to - from).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi }
        if delta <= -.pi { delta += 2 * .pi }
        return delta
    }

    /// Clockwise turns go forward in the track.
    public static func seconds(forTurn radians: Double) -> Double {
        radians / (2 * .pi) * secondsPerTurn
    }
}

/// The user's saved Spotify stations, in one JSON file.
public final class RadioStationStore {
    public static let limit = 10
    private let file: URL
    public private(set) var stations: [RadioStation]

    public init(file: URL) {
        self.file = file
        let data = try? Data(contentsOf: file)
        stations = data.flatMap { try? JSONDecoder().decode([RadioStation].self, from: $0) } ?? []
    }

    /// Adds a station. Returns false if that target is already saved or the dial is full.
    @discardableResult
    public func add(_ station: RadioStation) -> Bool {
        guard stations.count < Self.limit, !stations.contains(where: { $0.target == station.target }) else { return false }
        stations.append(station)
        save()
        return true
    }

    public func remove(target: String) {
        stations.removeAll { $0.target == target }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(stations) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
