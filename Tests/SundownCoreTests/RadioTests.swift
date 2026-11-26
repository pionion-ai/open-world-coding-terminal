import XCTest
import AppKit
@testable import SundownCore

final class RadioTests: XCTestCase {
    func testScratchTurnsTakeTheShortWayRound() {
        XCTAssertEqual(Scratch.turn(from: 0.1, to: 0.4), 0.3, accuracy: 1e-9)
        XCTAssertEqual(Scratch.turn(from: 3.1, to: -3.1), 2 * .pi - 6.2, accuracy: 1e-9, "crossing the 180° line is a small step forward")
        XCTAssertEqual(Scratch.turn(from: -3.1, to: 3.1), -(2 * .pi - 6.2), accuracy: 1e-9)
        XCTAssertEqual(Scratch.angle(x: 10, y: 20, centreX: 10, centreY: 10), .pi / 2, accuracy: 1e-9, "straight down on screen")
    }

    func testNowPlayingCarriesPositionAndLength() {
        let now = NowPlaying.parse("playing\nOpus\nEric Prydz\n62.5\n545.0\n")
        XCTAssertEqual(now, NowPlaying(state: .playing, track: "Opus", artist: "Eric Prydz", position: 62.5, duration: 545))
        XCTAssertEqual(NowPlaying.parse("paused\nOpus\nEric Prydz\n62,5\n545,0").position, 62.5, "a decimal comma is read too")
        XCTAssertNil(NowPlaying.parse("playing\nOpus\nEric Prydz\n10\n0").position, "no length, no timeline")
        XCTAssertNil(NowPlaying.parse("playing\nOpus\nEric Prydz").duration)
    }

    func testPositionMovesOnOnlyWhilePlaying() {
        let playing = NowPlaying(state: .playing, track: "A", position: 60, duration: 200)
        XCTAssertEqual(playing.position(after: 10), 70)
        XCTAssertEqual(playing.position(after: 500), 200, "never past the end")
        XCTAssertEqual(NowPlaying(state: .paused, track: "A", position: 60, duration: 200).position(after: 10), 60)
        XCTAssertNil(NowPlaying(state: .playing, track: "A").position(after: 10))
        XCTAssertEqual(NowPlaying.clock(102.9), "1:42")
        XCTAssertEqual(NowPlaying.clock(3723), "1:02:03")
    }

    func testOneTurnOfTheTimelineRingIsTheWholeSong() {
        XCTAssertEqual(Scratch.seek(from: 0, turn: .pi, duration: 240), 120, accuracy: 1e-9)
        XCTAssertEqual(Scratch.seek(from: 200, turn: -.pi / 2, duration: 240), 140, accuracy: 1e-9, "anticlockwise rewinds")
        XCTAssertEqual(Scratch.seek(from: 10, turn: -.pi, duration: 240), 0, "not before the start")
        XCTAssertEqual(Scratch.seek(from: 200, turn: .pi, duration: 240), 238, "and not into the next track")
        XCTAssertTrue(RadioScript.seek(to: 102.34, on: .spotify).contains("set player position to 102.3"))
        XCTAssertTrue(RadioScript.status(.spotify).contains("(duration of current track) / 1000"), "Spotify gives milliseconds")
        XCTAssertFalse(RadioScript.status(.music).contains("/ 1000"))
    }

    func testASongAlwaysGetsTheSameLook() {
        let opus = TripLink.signature(title: "Opus", artist: "Eric Prydz")
        XCTAssertEqual(opus, TripLink.signature(title: "OPUS", artist: "eric prydz"), "whatever its capitals")
        XCTAssertNotEqual(opus, TripLink.signature(title: "Opus", artist: "Someone Else"))
        XCTAssertEqual(opus, TripLink.Signature(hue: opus.hue, saturation: opus.saturation, scene: opus.scene))
        for title in ["A", "Neon Causeway", "Low Tide Drive", "ü", ""] {
            let look = TripLink.signature(title: title, artist: nil)
            XCTAssertTrue((0..<1).contains(look.hue), title)
            XCTAssertTrue((0.8...1.2).contains(look.saturation), title)
            XCTAssertTrue((0..<TripLink.sceneCount).contains(look.scene), title)
        }
        let scenes = Set((0..<120).map { TripLink.signature(title: "Song \($0)", artist: nil).scene })
        XCTAssertEqual(scenes.count, TripLink.sceneCount, "songs spread over every scene")
    }

    func testTripFollowsTheSongsProgressAndState() {
        XCTAssertEqual(TripLink.level(position: 60, duration: 240), 0.25)
        XCTAssertEqual(TripLink.level(position: 999, duration: 240), 1)
        XCTAssertEqual(TripLink.level(position: nil, duration: nil), 0.5, "no song: the middle setting")
        XCTAssertTrue(TripLink.pulses(.playing))
        XCTAssertFalse(TripLink.pulses(.paused))
        XCTAssertFalse(TripLink.pulses(.stopped))
        XCTAssertTrue(TripLink.pulses(.off), "radio not in use: keep its own beat")
        XCTAssertEqual(TripLink.hueStep(from: 0.9, to: 0.1), 0.2, accuracy: 1e-9, "the short way round the wheel")
        XCTAssertEqual(TripLink.hueStep(from: 0.1, to: 0.9), -0.2, accuracy: 1e-9)
    }

    func testScratchTurnsBecomeSeconds() {
        XCTAssertEqual(Scratch.seconds(forTurn: 2 * .pi), 6, accuracy: 1e-9)
        XCTAssertEqual(Scratch.seconds(forTurn: -.pi), -3, accuracy: 1e-9, "anticlockwise goes back")
    }

    func testScratchScriptSeeksAndResumes() {
        let script = RadioScript.scratch(by: -4.5, resume: true, on: .spotify)
        XCTAssertTrue(script.contains("(player position) + (-4.50)"))
        XCTAssertTrue(script.contains("if p < 0 then set p to 0"))
        XCTAssertTrue(script.contains("play"))
        XCTAssertFalse(RadioScript.scratch(by: 2, resume: false, on: .music).contains("\n    play"))
    }

    func testSpotifyLinkBecomesURI() {
        XCTAssertEqual(RadioStation.spotifyURI(from: "https://open.spotify.com/playlist/37i9dQZF1DX4sWSpwq3LiO?si=abc123"),
                       "spotify:playlist:37i9dQZF1DX4sWSpwq3LiO")
        XCTAssertEqual(RadioStation.spotifyURI(from: "  https://open.spotify.com/intl-de/album/4aawyAB9vmqN3uQ7FjRGTy  \n"),
                       "spotify:album:4aawyAB9vmqN3uQ7FjRGTy")
        XCTAssertEqual(RadioStation.spotifyURI(from: "spotify:artist:0OdUWJ0sBjDrqHygGUXeCF"), "spotify:artist:0OdUWJ0sBjDrqHygGUXeCF")
        XCTAssertEqual(RadioStation.spotifyURI(from: "https://open.spotify.com/track/11dFghVXANMlKmJXsNCbNl"), "spotify:track:11dFghVXANMlKmJXsNCbNl")
    }

    func testThingsThatAreNotSpotifyLinksAreRejected() {
        for text in ["", "hello", "https://example.com/playlist/abc", "https://open.spotify.com/", "https://open.spotify.com/user/bob",
                     "spotify:playlist:", "spotify:playlist:abc\" & (do shell script \"x\")", "https://open.spotify.com/playlist/abc def"] {
            XCTAssertNil(RadioStation.spotifyURI(from: text), text)
        }
    }

    func testScriptsQuoteNamesSafely() {
        let script = RadioScript.play(RadioStation(name: "x", target: #"My "Best" \ Mix"#), on: .music)
        XCTAssertTrue(script.contains(#"play playlist "My \"Best\" \\ Mix""#), script)
        XCTAssertTrue(script.contains(#"application id "com.apple.Music""#))
        let spotify = RadioScript.play(RadioStation(name: "x", target: "spotify:playlist:abc"), on: .spotify)
        XCTAssertTrue(spotify.contains(#"play track "spotify:playlist:abc""#))
        XCTAssertTrue(spotify.contains(#"application id "com.spotify.client""#))
    }

    func testStatusScriptNeverLaunchesThePlayer() {
        for player in RadioPlayer.allCases {
            let script = RadioScript.status(player)
            XCTAssertTrue(script.contains("is running"), "must check before telling the app anything")
        }
    }

    func testTransportScripts() {
        XCTAssertTrue(RadioScript.transport(.toggle, on: .spotify).contains("playpause"))
        XCTAssertTrue(RadioScript.transport(.next, on: .music).contains("next track"))
        XCTAssertTrue(RadioScript.transport(.previous, on: .music).contains("previous track"))
        XCTAssertTrue(RadioScript.transport(.pause, on: .spotify).contains("pause"))
    }

    func testParseStatus() {
        XCTAssertEqual(NowPlaying.parse("playing\nNight Drive\nThe Coast\n"), NowPlaying(state: .playing, track: "Night Drive", artist: "The Coast"))
        XCTAssertEqual(NowPlaying.parse("paused\nSong\n"), NowPlaying(state: .paused, track: "Song", artist: nil))
        XCTAssertEqual(NowPlaying.parse("off"), NowPlaying(state: .off))
        XCTAssertEqual(NowPlaying.parse("stopped\n"), NowPlaying(state: .stopped))
        XCTAssertEqual(NowPlaying.parse(""), NowPlaying(state: .off))
        XCTAssertEqual(NowPlaying.parse("kAEPlaying garbage"), NowPlaying(state: .off))
        XCTAssertEqual(NowPlaying(state: .playing, track: "A", artist: "B").line, "A — B")
        XCTAssertEqual(NowPlaying(state: .playing, track: "A").line, "A")
        XCTAssertNil(NowPlaying(state: .off).line)
    }

    func testParsePlaylists() {
        XCTAssertEqual(RadioScript.parsePlaylists("Chill, Vol. 1\nRun\n\nRun\n"), ["Chill, Vol. 1", "Run"])
        XCTAssertEqual(RadioScript.parsePlaylists(""), [])
    }

    func testStationStore() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sd-radio-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = RadioStationStore(file: file)
        XCTAssertEqual(store.stations, [])
        XCTAssertTrue(store.add(RadioStation(name: "Night", target: "spotify:playlist:a")))
        XCTAssertFalse(store.add(RadioStation(name: "Again", target: "spotify:playlist:a")), "same target twice")
        XCTAssertTrue(store.add(RadioStation(name: "Day", target: "spotify:playlist:b")))
        XCTAssertEqual(RadioStationStore(file: file).stations.map(\.name), ["Night", "Day"])
        store.remove(target: "spotify:playlist:a")
        XCTAssertEqual(RadioStationStore(file: file).stations.map(\.name), ["Day"])
        try Data("nonsense".utf8).write(to: file)
        XCTAssertEqual(RadioStationStore(file: file).stations, [])
    }

    func testStoreIsCapped() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sd-radio-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = RadioStationStore(file: file)
        for i in 0..<20 { _ = store.add(RadioStation(name: "s\(i)", target: "spotify:playlist:p\(i)")) }
        XCTAssertEqual(store.stations.count, RadioStationStore.limit)
    }

    /// Compiles every script against the real apps' scripting dictionaries. Compiling
    /// sends the apps nothing, so it neither launches them nor asks for permission.
    func testScriptsCompileForInstalledPlayers() throws {
        var checked = 0
        for player in RadioPlayer.allCases {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) != nil else { continue }
            var scripts = [RadioScript.status(player), RadioScript.transport(.toggle, on: player), RadioScript.transport(.next, on: player),
                           RadioScript.transport(.previous, on: player), RadioScript.transport(.pause, on: player),
                           RadioScript.play(RadioStation(name: "n", target: player == .spotify ? "spotify:playlist:abc" : #"A "quoted" list"#), on: player)]
            if player == .music { scripts.append(RadioScript.musicPlaylists) }
            for script in scripts {
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("sd-\(UUID().uuidString).scpt")
                defer { try? FileManager.default.removeItem(at: out) }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
                process.arguments = ["-o", out.path, "-e", script]
                let err = Pipe()
                process.standardError = err
                try process.run()
                let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0, "\(player): \(problem)\n\(script)")
                checked += 1
            }
        }
        print("compiled \(checked) radio scripts")
        try XCTSkipIf(checked == 0, "neither Spotify nor Apple Music is installed")
    }
}
