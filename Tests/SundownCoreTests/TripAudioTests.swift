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
        // Follow it through four full rounds, noting each form and how long it stayed.
        var seen: [Int] = [0]
        var stayed: [Int: Double] = [:]
        var since = 0.0
        var second = 12.0
        while seen.filter({ $0 == 0 }).count < 5 && second < 2000 {
            director.update(at: second, loudness: nil, silent: false)
            if director.scene != seen.last {
                stayed[seen.last!] = second - since
                since = second
                seen.append(director.scene)
            }
            second += 0.5
        }
        let rounds = seen.split(separator: 0).map(Array.init)
        XCTAssertEqual(rounds.count, 4)
        let withoutTorus = Array(1..<TripDirector.sceneCount).filter { $0 != TripDirector.torus }
        XCTAssertEqual(rounds[0], withoutTorus, "from the dark to the peak, in order, passing over the torus")
        XCTAssertEqual(rounds[1], withoutTorus)
        XCTAssertEqual(rounds[2], withoutTorus)
        XCTAssertEqual(rounds[3], Array(1..<TripDirector.sceneCount), "the torus has its turn one round in four")
        XCTAssertEqual(stayed[TripDirector.space] ?? 0, 26.5, accuracy: 0.6, "Space stays more than twice as long")
        XCTAssertEqual(stayed[5] ?? 0, 12, accuracy: 0.6)
    }

    func testSpaceIsCommonAndTheTorusRare() {
        func width(_ form: Int) -> Double { TripDirector.range(of: form).upperBound - TripDirector.range(of: form).lowerBound }
        XCTAssertEqual(width(TripDirector.space) / width(5), 2.2, accuracy: 0.01)
        XCTAssertEqual(width(TripDirector.torus) / width(5), 0.3, accuracy: 0.01)
        XCTAssertEqual(TripDirector.range(of: 1).lowerBound, 0)
        XCTAssertEqual(TripDirector.range(of: TripDirector.sceneCount - 1).upperBound, 1, accuracy: 1e-9)
        // Across every loudness, how often each form is the one called for.
        var counts = [Int](repeating: 0, count: TripDirector.sceneCount)
        for step in 0..<10_000 { counts[TripDirector.form(for: Double(step) / 10_000)] += 1 }
        XCTAssertEqual(counts[0], 0, "sound never calls for the dark")
        XCTAssertGreaterThan(counts[TripDirector.space], counts[5] * 2)
        XCTAssertLessThan(counts[TripDirector.torus] * 3, counts[5])
        XCTAssertEqual(TripDirector.form(for: 0), 1)
        XCTAssertEqual(TripDirector.form(for: 1), TripDirector.sceneCount - 1)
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
        director.update(at: 0, loudness: 0.5, silent: false)        // the middle of the range belongs to Space
        XCTAssertEqual(director.scene, TripDirector.space)
        for second in stride(from: 8.0, to: 20, by: 0.5) {
            director.update(at: second, loudness: second.truncatingRemainder(dividingBy: 1) == 0 ? 0.55 : 0.56, silent: false)
        }
        XCTAssertEqual(director.scene, TripDirector.space, "hovering inside a form's own range does not move it")
        let top = TripDirector.range(of: TripDirector.space).upperBound
        for second in stride(from: 20.0, to: 27, by: 0.5) { director.update(at: second, loudness: top + 0.01, silent: false) }
        XCTAssertEqual(director.scene, TripDirector.space, "nor does sitting just over its edge")
    }

    func testSilenceIsTheDarkAndSoundBringsItBack() {
        var director = TripDirector()
        director.update(at: 0, loudness: 0.7, silent: false)
        director.update(at: 1, loudness: 0, silent: true)
        XCTAssertEqual(director.scene, 0, "no waiting to fall into the dark")
        director.update(at: 1.5, loudness: 0.38, silent: false)
        XCTAssertEqual(director.scene, 5)
    }

    func testSkipAndLock() {
        var director = TripDirector()
        director.update(at: 0, loudness: 0.5, silent: false)
        director.skip(1, at: 1)
        XCTAssertEqual(director.scene, 7)
        director.update(at: 10, loudness: 0.05, silent: false)
        XCTAssertEqual(director.scene, 7, "a skip holds against the music for a while")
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
        XCTAssertEqual(director.scene, 7, "the same loudness for half a minute still gets a change of form")
        var onSpiral = TripDirector()
        onSpiral.update(at: 0, loudness: TripDirector.range(of: 7).lowerBound + 0.01, silent: false)
        XCTAssertEqual(onSpiral.scene, 7)
        for second in stride(from: 1.0, through: 29, by: 1) { onSpiral.update(at: second, loudness: TripDirector.range(of: 7).lowerBound + 0.01, silent: false) }
        XCTAssertEqual(onSpiral.scene, 9, "the nudge passes over the torus")
        var skipping = TripDirector()
        skipping.update(at: 0, loudness: TripDirector.range(of: 7).lowerBound + 0.01, silent: false)
        skipping.skip(1, at: 1)
        XCTAssertEqual(skipping.scene, TripDirector.torus, "but the arrows still reach it")
        var other = TripDirector()
        other.update(at: 0, loudness: 0.5, silent: false)
        other.songChanged(to: 10, at: 2)
        XCTAssertEqual(other.scene, 10)
        var song = TripDirector()
        song.update(at: 0, loudness: 0.1, silent: false)
        song.songChanged(to: TripDirector.torus, at: 1)
        XCTAssertEqual(song.scene, TripDirector.space, "a song that would have had the torus gets Space")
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
