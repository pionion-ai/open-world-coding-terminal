import XCTest
@testable import SundownCore

final class TripAudioTests: XCTestCase {
    private func tone(_ hertz: Double, amplitude: Float = 0.5, rate: Double = 48000) -> [Float] {
        (0..<SpectrumAnalyzer.size).map { amplitude * Float(sin(2 * Double.pi * hertz * Double($0) / rate)) }
    }

    private func strongest(_ bands: [Float]) -> Int { bands.firstIndex(of: bands.max()!)! }

    func testBandsFollowPitch() {
        let analyzer = SpectrumAnalyzer()
        let bass = strongest(analyzer.bands(samples: tone(80), sampleRate: 48000))
        let mid = strongest(analyzer.bands(samples: tone(1000), sampleRate: 48000))
        let high = strongest(analyzer.bands(samples: tone(9000), sampleRate: 48000))
        XCTAssertLessThan(bass, 4, "within the four bands counted as bass")
        XCTAssertTrue((6...10).contains(mid), "\(mid)")
        XCTAssertGreaterThan(high, 12)
        XCTAssertLessThan(bass, mid)
        XCTAssertLessThan(mid, high)
    }

    func testSilenceAndShortInputGiveNothing() {
        let analyzer = SpectrumAnalyzer()
        XCTAssertEqual(analyzer.bands(samples: [Float](repeating: 0, count: SpectrumAnalyzer.size), sampleRate: 48000).max(), 0)
        XCTAssertEqual(analyzer.bands(samples: [0.5, 0.5], sampleRate: 48000).count, SpectrumAnalyzer.bandCount)
        XCTAssertEqual(SpectrumAnalyzer.edge(0), 40, accuracy: 0.01)
        XCTAssertEqual(SpectrumAnalyzer.edge(SpectrumAnalyzer.bandCount), 16000, accuracy: 0.5)
    }

    func testTrackerRisesWithSoundAndFallsInSilence() {
        var tracker = AudioLevelTracker()
        XCTAssertFalse(tracker.levels.heard)
        var loud = [Float](repeating: 0.001, count: 16)
        loud[1] = 0.2
        for _ in 0..<40 { tracker.feed(bands: loud, rms: 0.2, dt: 0.02) }
        XCTAssertTrue(tracker.levels.heard)
        XCTAssertGreaterThan(tracker.levels.bass, 0.3)
        XCTAssertGreaterThan(tracker.levels.volume, 0.8)
        XCTAssertLessThan(tracker.levels.treble, tracker.levels.bass)
        XCTAssertEqual(tracker.levels.silentFor, 0)
        for _ in 0..<150 { tracker.feed(bands: [Float](repeating: 0, count: 16), rms: 0, dt: 0.02) }
        XCTAssertLessThan(tracker.levels.volume, 0.02)
        XCTAssertEqual(tracker.levels.silentFor, 3, accuracy: 0.05)
        XCTAssertTrue(tracker.levels.heard, "having heard sound once is remembered")
    }

    func testLoudnessIsRelativeToTheMusicsOwnRange() {
        var tracker = AudioLevelTracker()
        let bands = [Float](repeating: 0.05, count: 16)
        for _ in 0..<200 { tracker.feed(bands: bands, rms: 0.3, dt: 0.02) }
        let atPeak = tracker.levels.loudness
        for _ in 0..<200 { tracker.feed(bands: bands, rms: 0.03, dt: 0.02) }
        XCTAssertGreaterThan(atPeak, 0.85)
        XCTAssertLessThan(tracker.levels.loudness, 0.45, "a quiet passage after a loud one reads as quiet")
    }

    func testBeatsAreCountedOnBassJumps() {
        var tracker = AudioLevelTracker()
        var quiet = [Float](repeating: 0.02, count: 16), kick = quiet
        for band in 0..<4 { quiet[band] = 0.002; kick[band] = 0.3 }
        for beat in 0..<8 {
            tracker.feed(bands: kick, rms: 0.2, dt: 0.02)
            for _ in 0..<20 { tracker.feed(bands: quiet, rms: 0.1, dt: 0.02) }
            XCTAssertEqual(tracker.levels.beats, beat + 1)
        }
    }

    // MARK: Director

    func testWithoutSoundFormsClimbOnAClockAndFallBack() {
        var director = TripDirector()
        for second in stride(from: 0.0, through: 11.9, by: 0.5) { director.update(at: second, loudness: nil, silent: false) }
        XCTAssertEqual(director.scene, 0)
        var seen = [0]
        for second in stride(from: 12.0, through: Double(TripDirector.sceneCount) * 12 + 4, by: 0.5) {
            director.update(at: second, loudness: nil, silent: false)
            if director.scene != seen.last { seen.append(director.scene) }
        }
        XCTAssertEqual(seen, Array(0..<TripDirector.sceneCount) + [0], "from the dark to the peak, then the dark again")
    }

    func testLoudnessPicksTheFormAfterADwell() {
        var director = TripDirector()
        director.update(at: 0.1, loudness: 0.2, silent: false)
        XCTAssertEqual(director.scene, 3, "sound heard: out of the dark at once")
        director.update(at: 3, loudness: 0.95, silent: false)
        XCTAssertEqual(director.scene, 3, "a drop three seconds in has to wait out the dwell")
        director.update(at: 7.2, loudness: 0.95, silent: false)
        XCTAssertEqual(director.scene, TripDirector.sceneCount - 1, "then it jumps straight to the peak")
        director.update(at: 15, loudness: 0.05, silent: false)
        XCTAssertEqual(director.scene, 1, "and a quiet passage brings it down")
    }

    func testHoveringOnAnEdgeDoesNotFlipFlop() {
        var director = TripDirector()
        director.update(at: 0, loudness: 0.5, silent: false)        // half way along the twelve lit forms: form 7
        XCTAssertEqual(director.scene, 7)
        for second in stride(from: 8.0, to: 20, by: 0.5) {
            director.update(at: second, loudness: second.truncatingRemainder(dividingBy: 1) == 0 ? 0.55 : 0.56, silent: false)
        }
        XCTAssertEqual(director.scene, 7, "hovering inside a form's own range does not move it")
    }

    func testSilenceIsTheDarkAndSoundBringsItBack() {
        var director = TripDirector()
        director.update(at: 0, loudness: 0.7, silent: false)
        director.update(at: 1, loudness: 0, silent: true)
        XCTAssertEqual(director.scene, 0, "no waiting to fall into the dark")
        director.update(at: 1.5, loudness: 0.4, silent: false)
        XCTAssertEqual(director.scene, 5)
    }

    func testSkipAndLock() {
        var director = TripDirector()
        director.update(at: 0, loudness: 0.5, silent: false)
        director.skip(1, at: 1)
        XCTAssertEqual(director.scene, 8)
        director.update(at: 10, loudness: 0.05, silent: false)
        XCTAssertEqual(director.scene, 8, "a skip holds against the music for a while")
        director.update(at: 22, loudness: 0.05, silent: false)
        XCTAssertEqual(director.scene, 1, "then the music takes over again")
        director.locked = true
        director.update(at: 60, loudness: 0.99, silent: false)
        director.songChanged(to: 6, at: 61)
        director.update(at: 62, loudness: 0, silent: true)
        XCTAssertEqual(director.scene, 1, "locked: nothing moves it")
        director.skip(-1, at: 63)
        XCTAssertEqual(director.scene, TripDirector.sceneCount - 1, "except the person: back from the first lit form wraps to the last")
        director.skip(1, at: 64)
        XCTAssertEqual(director.scene, 1, "skipping never lands on the dark")
    }

    func testRestlessNudgeAndSongChange() {
        var director = TripDirector()
        director.update(at: 0, loudness: 0.5, silent: false)
        for second in stride(from: 1.0, through: 29, by: 1) { director.update(at: second, loudness: 0.5, silent: false) }
        XCTAssertEqual(director.scene, 8, "the same loudness for half a minute still gets a change of form")
        var other = TripDirector()
        other.update(at: 0, loudness: 0.5, silent: false)
        other.songChanged(to: 6, at: 2)
        XCTAssertEqual(other.scene, 6)
        other.songChanged(to: 0, at: 3)
        XCTAssertEqual(other.scene, 1, "a song is never given the dark")
    }

    // MARK: Changing form

    func testEveryChangeRunsFromStartToFinishWithoutAJump() {
        for from in 0..<TripDirector.sceneCount {
            for to in 0..<TripDirector.sceneCount where to != from {
                var cut = TripCut(showing: from)
                var last = 0.0
                var steps = 0
                cut.update(target: to, dt: 1.0 / 60)
                XCTAssertTrue(cut.cutting)
                XCTAssertEqual(cut.progress, 0, "a change starts from nothing")
                while cut.cutting && steps < 1000 {
                    XCTAssertEqual(cut.showing, from)
                    XCTAssertEqual(cut.coming, to, "only these two forms are ever on screen")
                    XCTAssertGreaterThanOrEqual(cut.progress, last, "it never goes backwards")
                    XCTAssertLessThan(cut.progress - last, 0.02, "and never leaps")
                    last = cut.progress
                    cut.update(target: to, dt: 1.0 / 60)
                    steps += 1
                }
                XCTAssertEqual(cut.showing, to)
                XCTAssertEqual(Double(steps) / 60, TripCut.seconds, accuracy: 0.05)
            }
        }
    }

    func testANewTargetWaitsForTheChangeUnderWay() {
        var cut = TripCut(showing: 6)
        cut.update(target: 10, dt: 0.1)
        for _ in 0..<10 { cut.update(target: 0, dt: 0.1) }       // silence falls a second into the change
        XCTAssertEqual(cut.coming, 10, "the change in progress is not abandoned half-way")
        for _ in 0..<40 { cut.update(target: 0, dt: 0.1) }
        XCTAssertEqual(cut.shown, 0, "then the next one runs")
        for _ in 0..<40 { cut.update(target: 0, dt: 0.1) }
        XCTAssertEqual(cut.showing, 0)
        XCTAssertFalse(cut.cutting)
        cut.update(target: 0, dt: 0.1)
        XCTAssertFalse(cut.cutting, "no change to the form already showing")
    }
}
