import XCTest
@testable import SundownCore

final class SoundtrackTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testCreditAddsUpPerSong() {
        var soundtrack = Soundtrack()
        soundtrack.credit(title: "Opus", artist: "Eric Prydz", now: t0) { $0.linesAdded += 40; $0.costUSD += 0.5 }
        soundtrack.credit(title: "opus", artist: "ERIC PRYDZ", now: t0.addingTimeInterval(60)) { $0.linesAdded += 2; $0.seconds += 60 }
        soundtrack.credit(title: "Opus", artist: "Someone Else", now: t0) { $0.linesAdded += 1 }
        let stats = soundtrack.stats(title: "Opus", artist: "Eric Prydz")
        XCTAssertEqual(stats?.linesAdded, 42, "the same song, whatever its capitals")
        XCTAssertEqual(stats?.costUSD, 0.5)
        XCTAssertEqual(stats?.lastPlayed, t0.addingTimeInterval(60))
        XCTAssertEqual(soundtrack.tracks.count, 2, "a cover by someone else is another song")
        soundtrack.credit(title: "", artist: nil, now: t0) { $0.linesAdded += 9 }
        XCTAssertEqual(soundtrack.tracks.count, 2, "nothing playing, nothing credited")
    }

    func testChartsAndAwards() {
        var soundtrack = Soundtrack()
        soundtrack.credit(title: "A", artist: nil, now: t0) { $0.linesAdded = 300; $0.costUSD = 1; $0.seconds = 200 }
        soundtrack.credit(title: "B", artist: nil, now: t0) { $0.linesAdded = 20; $0.costUSD = 6; $0.seconds = 100 }
        soundtrack.credit(title: "C", artist: nil, now: t0) { $0.seconds = 900 }
        XCTAssertEqual(soundtrack.chart(by: .lines, limit: 5).map(\.title), ["A", "B"], "songs with nothing written stay off the chart")
        XCTAssertEqual(soundtrack.chart(by: .cost, limit: 1).map(\.title), ["B"])
        XCTAssertEqual(soundtrack.chart(by: .time, limit: 5).first?.title, "C")
        XCTAssertEqual(soundtrack.award(for: soundtrack.stats(title: "A", artist: nil)!), "Your coding anthem")
        XCTAssertEqual(soundtrack.award(for: soundtrack.stats(title: "B", artist: nil)!), "Your priciest track")
        XCTAssertEqual(soundtrack.award(for: soundtrack.stats(title: "C", artist: nil)!), "Your long player")
    }

    func testLinesPerMinuteNeedsAMinute() {
        var soundtrack = Soundtrack()
        soundtrack.credit(title: "A", artist: nil, now: t0) { $0.linesAdded = 30; $0.seconds = 30 }
        XCTAssertNil(soundtrack.stats(title: "A", artist: nil)?.linesPerMinute)
        soundtrack.credit(title: "A", artist: nil, now: t0) { $0.seconds += 150 }
        XCTAssertEqual(soundtrack.stats(title: "A", artist: nil)?.linesPerMinute, 10)
    }

    func testOldestSongsDropOutPastTheLimit() {
        var soundtrack = Soundtrack()
        for n in 0...Soundtrack.limit {
            soundtrack.credit(title: "Song \(n)", artist: nil, now: t0.addingTimeInterval(Double(n))) { $0.toolCalls += 1 }
        }
        XCTAssertEqual(soundtrack.tracks.count, Soundtrack.limit)
        XCTAssertNil(soundtrack.stats(title: "Song 0", artist: nil))
        XCTAssertNotNil(soundtrack.stats(title: "Song 1", artist: nil))
    }

    func testListeningTimeComesFromThePlayersPosition() {
        func playing(_ position: Double?, track: String = "Opus") -> NowPlaying {
            NowPlaying(state: .playing, track: track, artist: "A", position: position, duration: 300)
        }
        XCTAssertEqual(Soundtrack.listened(from: playing(60), to: playing(64), wall: 4), 4)
        XCTAssertEqual(Soundtrack.listened(from: playing(60), to: playing(60), wall: 4), 0, "the position did not move: nothing was heard")
        XCTAssertEqual(Soundtrack.listened(from: playing(60), to: playing(64), wall: 3600), 0, "an hour between readings is not an hour of listening")
        XCTAssertEqual(Soundtrack.listened(from: playing(290), to: playing(2), wall: 4), 4, "the song came round again")
        XCTAssertEqual(Soundtrack.listened(from: playing(60), to: playing(200), wall: 4), 4, "a seek forward is not listening to what was skipped")
        XCTAssertEqual(Soundtrack.listened(from: playing(60), to: playing(4, track: "Other"), wall: 4), 0, "a different song starts its own count")
        XCTAssertEqual(Soundtrack.listened(from: playing(60), to: NowPlaying(state: .paused, track: "Opus", artist: "A", position: 62, duration: 300), wall: 4), 0)
        XCTAssertEqual(Soundtrack.listened(from: NowPlaying(state: .off), to: playing(3), wall: 4), 0)
        XCTAssertEqual(Soundtrack.listened(from: playing(nil), to: playing(nil), wall: 4), 4, "no position given: the time that passed, while it says playing")
    }

    func testOldRunawayTimesAreClearedOnce() throws {
        let old = Data(#"{"tracks":{"a":{"title":"A","seconds":10470,"costUSD":1.5,"outputTokens":0,"linesAdded":40,"linesRemoved":0,"toolCalls":3,"turns":1,"moves":0,"lastPlayed":0}}}"#.utf8)
        var soundtrack = try JSONDecoder().decode(Soundtrack.self, from: old)
        XCTAssertEqual(soundtrack.tracks["a"]?.seconds, 0, "times from before the fix cannot be trusted")
        XCTAssertEqual(soundtrack.tracks["a"]?.linesAdded, 40, "everything else is kept")
        soundtrack.credit(title: "A", artist: nil, now: Date(timeIntervalSince1970: 5)) { $0.seconds += 12 }
        let again = try JSONDecoder().decode(Soundtrack.self, from: JSONEncoder().encode(soundtrack))
        XCTAssertEqual(again.stats(title: "A", artist: nil)?.seconds, 12, "and new times survive being saved and read back")
    }

    func testCompactFigures() {
        XCTAssertEqual(Soundtrack.compact(950), "950")
        XCTAssertEqual(Soundtrack.compact(1240), "1.2k")
        XCTAssertEqual(Soundtrack.compact(34_900), "34k")
        XCTAssertEqual(Soundtrack.compact(1_250_000), "1.2M")
    }

    func testStatusLineTotalsAreParsed() {
        let line = Data(#"{"sundown_status":{"cost":{"total_cost_usd":1.5,"total_lines_added":120,"total_lines_removed":8},"context_window":{"total_output_tokens":4200,"used_percentage":10}}}"#.utf8)
        guard case .status(let snapshot)? = EventParser.parse(line: line) else { return XCTFail("not a status") }
        XCTAssertEqual(snapshot.linesAdded, 120)
        XCTAssertEqual(snapshot.linesRemoved, 8)
        XCTAssertEqual(snapshot.outputTokens, 4200)
        guard case .status(let bare)? = EventParser.parse(line: Data(#"{"sundown_status":{"cost":{"total_cost_usd":1}}}"#.utf8)) else { return XCTFail() }
        XCTAssertNil(bare.linesAdded)
    }
}
