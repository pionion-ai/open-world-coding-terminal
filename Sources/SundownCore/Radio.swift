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
    /// Seconds into the track when it was read, and the track's length, when the player gives them.
    public var position: Double?
    public var duration: Double?

    public init(state: State, track: String? = nil, artist: String? = nil, position: Double? = nil, duration: Double? = nil) {
        self.state = state
        self.track = track
        self.artist = artist
        self.position = position
        self.duration = duration
    }

    /// Where the track is `elapsed` seconds after it was read: it moves on only while playing,
    /// and never past the end.
    public func position(after elapsed: TimeInterval) -> Double? {
        guard let position, let duration, duration > 0 else { return nil }
        return min(duration, max(0, position + (state == .playing ? max(0, elapsed) : 0)))
    }

    /// "1:42", or "1:02:03" for anything an hour or longer.
    public static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
                             : String(format: "%d:%02d", total / 60, total % 60)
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
        // AppleScript writes numbers the way the Mac's region does, so a decimal comma is possible.
        func seconds(_ index: Int) -> Double? { field(index).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } }
        let duration = seconds(4).flatMap { $0 > 0 ? $0 : nil }
        return NowPlaying(state: state, track: field(1), artist: field(2), position: duration == nil ? nil : seconds(3), duration: duration)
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
                set n to (name of current track) & linefeed & (artist of current track)
            on error
                return t
            end try
            try
                return t & linefeed & n & linefeed & (player position) & linefeed & \(player == .spotify ? "((duration of current track) / 1000)" : "(duration of current track)")
            on error
                return t & linefeed & n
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

    /// Jumps to a point in the track, in seconds from its start.
    public static func seek(to seconds: Double, on player: RadioPlayer) -> String {
        tell(player, "set player position to \(String(format: "%.1f", max(0, seconds)))")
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

    /// The timeline ring: one full turn is the whole song. Where a turn from `start` lands,
    /// kept inside the track and a moment short of its end so it does not skip to the next one.
    public static func seek(from start: Double, turn radians: Double, duration: Double) -> Double {
        guard duration > 0 else { return 0 }
        return min(max(0, duration - 2), max(0, start + radians / (2 * .pi) * duration))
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

/// How the trip visualiser follows the music, from the little the radio knows about it.
public enum TripLink {
    /// A song's look: where its colours sit, how strong they are, and which scene it opens on.
    public struct Signature: Equatable, Sendable {
        /// 0..<1, a turn round the colour wheel.
        public var hue: Double
        /// 0.8...1.2
        public var saturation: Double
        /// 0..<sceneCount
        public var scene: Int
    }

    /// The scenes a song can open on. The trip has one more, the dark, which no song is given.
    public static let sceneCount = 12

    /// The same song always gets the same look. Uses its own hash, because Swift's changes every launch.
    public static func signature(title: String, artist: String?) -> Signature {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (title + "\u{1F}" + (artist ?? "")).lowercased().utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        let hue = Double(hash % 3600) / 3600
        let saturation = 0.8 + Double((hash >> 16) % 400) / 1000
        return Signature(hue: hue, saturation: saturation, scene: Int((hash >> 40) % UInt64(sceneCount)))
    }

    /// How far through the song, 0...1: calm at the start, fullest near the end. Half when unknown.
    public static func level(position: Double?, duration: Double?) -> Double {
        guard let position, let duration, duration > 0 else { return 0.5 }
        return min(1, max(0, position / duration))
    }

    /// Whether the picture should swell on the beat: yes while music plays, no while it is paused
    /// or stopped. With the radio not in use there is nothing to go by, so it keeps its own beat.
    public static func pulses(_ state: NowPlaying.State) -> Bool {
        state == .playing || state == .off
    }

    /// The shortest way round the colour wheel from one hue to another, as a signed part of a turn.
    public static func hueStep(from: Double, to: Double) -> Double {
        var step = (to - from).truncatingRemainder(dividingBy: 1)
        if step > 0.5 { step -= 1 }
        if step < -0.5 { step += 1 }
        return step
    }
}
