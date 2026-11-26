import Accelerate
import Foundation

/// Splits a block of sound into frequency bands. Analysis only: nothing is kept.
public final class SpectrumAnalyzer {
    public static let size = 1024
    public static let bandCount = 16
    static let lowest = 40.0, highest = 16000.0

    private let setup: FFTSetup
    private let window: [Float]

    public init() {
        setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))!
        var hann = [Float](repeating: 0, count: Self.size)
        vDSP_hann_window(&hann, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
        window = hann
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// The frequency each band starts at; band `bandCount` is the top edge.
    public static func edge(_ band: Int) -> Double {
        lowest * pow(highest / lowest, Double(band) / Double(bandCount))
    }

    /// The average strength in each of sixteen bands, low to high, for `size` samples of mono sound.
    public func bands(samples: [Float], sampleRate: Double) -> [Float] {
        guard samples.count >= Self.size, sampleRate > 0 else { return [Float](repeating: 0, count: Self.bandCount) }
        let half = Self.size / 2
        var windowed = [Float](repeating: 0, count: Self.size)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(Self.size))
        var real = [Float](repeating: 0, count: half), imaginary = [Float](repeating: 0, count: half)
        var magnitudes = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { pointer in
                    pointer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(half))
            }
        }
        var scale = Float(1.0 / Double(Self.size))
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(half))
        let binWidth = sampleRate / Double(Self.size)
        return (0..<Self.bandCount).map { band in
            let from = min(half - 1, max(1, Int(Self.edge(band) / binWidth)))
            let to = min(half, max(from + 1, Int(Self.edge(band + 1) / binWidth)))
            return magnitudes[from..<to].reduce(0, +) / Float(to - from)
        }
    }
}

/// What the picture is given about the sound at one moment. Everything is 0...1.
public struct AudioLevels: Equatable, Sendable {
    public var volume: Float = 0
    public var bass: Float = 0
    public var mid: Float = 0
    public var treble: Float = 0
    public var bands = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    /// Loudness over the last few seconds against the loudest the music has been: quiet passage or drop.
    public var loudness: Float = 0
    /// Goes up by one on each beat heard in the bass.
    public var beats = 0
    /// Seconds since anything was heard.
    public var silentFor: Double = 0
    /// Sound has been heard at least once, so the picture can trust what it hears.
    public var heard = false

    public init() {}
}

/// Turns raw band strengths into steady 0...1 levels: it follows the music's own range,
/// rises quickly and falls slowly, and marks beats.
public struct AudioLevelTracker: Sendable {
    public static let silence: Float = 0.0006
    public private(set) var levels = AudioLevels()
    private var peak: Float = 0.002          // the loudest band lately; everything is measured against it
    private var loudPeak: Float = 0.002      // the loudest the music has been over a longer stretch
    private var bassAverage: Float = 0
    private var sinceBeat = 1.0

    public init() {}

    /// `bands` from the analyzer, `rms` the block's overall level, `dt` seconds since the last block.
    public mutating func feed(bands: [Float], rms: Float, dt: Double) {
        let step = Float(max(0.001, min(0.25, dt)))
        if rms < Self.silence {
            levels.silentFor += Double(step)
            let fall = powf(0.02, step)          // everything dies away within a second
            levels.volume *= fall
            levels.bass *= fall
            levels.mid *= fall
            levels.treble *= fall
            levels.bands = levels.bands.map { $0 * fall }
            levels.loudness *= powf(0.3, step)
            return
        }
        levels.silentFor = 0
        levels.heard = true
        // Higher bands carry less energy; lift them so the picture is not all bass.
        let lifted = bands.enumerated().map { $0.element * (1 + Float($0.offset) * 0.35) }
        peak = max(peak * powf(0.75, step), lifted.max() ?? 0, 0.002)
        let attack = 1 - powf(0.0005, step), release = 1 - powf(0.08, step)
        func follow(_ old: Float, _ new: Float) -> Float { old + (new - old) * (new > old ? attack : release) }
        let normal = lifted.map { min(1, sqrtf($0 / peak)) }
        levels.bands = zip(levels.bands, normal).map(follow)
        func mean(_ range: Range<Int>) -> Float { normal[range].reduce(0, +) / Float(range.count) }
        // The lowest bands share a couple of coarse frequency steps, so bass takes the first four.
        let bassNow = mean(0..<4)
        levels.bass = follow(levels.bass, bassNow)
        levels.mid = follow(levels.mid, mean(5..<10))
        levels.treble = follow(levels.treble, mean(11..<16))

        loudPeak = max(loudPeak * powf(0.985, step), rms, 0.002)
        let volumeNow = min(1, sqrtf(rms / loudPeak))
        levels.volume = follow(levels.volume, volumeNow)
        levels.loudness += (volumeNow - levels.loudness) * (1 - powf(0.55, step))   // a few seconds' memory

        // A beat is the bass jumping well above its recent average, at most four a second.
        sinceBeat += Double(step)
        if bassNow > max(0.35, bassAverage * 1.35) && sinceBeat > 0.25 {
            levels.beats += 1
            sinceBeat = 0
        }
        bassAverage += (bassNow - bassAverage) * (1 - powf(0.2, step))
    }
}

/// Decides which form the trip shows. Scene 0 is the dark; the rest climb in intensity.
public struct TripDirector: Equatable, Sendable {
    public static let sceneCount = 13
    /// A form stays at least this long before the music can move it on.
    public static let dwell: TimeInterval = 7
    /// Without sound to follow, forms change on this clock.
    public static let clockStep: TimeInterval = 12
    /// After a manual skip the director leaves that choice alone for this long.
    public static let holdAfterSkip: TimeInterval = 20
    /// The same form for this long gets a nudge to a neighbour, for variety.
    public static let restless: TimeInterval = 28

    /// Where two forms sit in the running order. These must match the order in the trip's shader.
    public static let space = 6
    public static let torus = 8
    /// How often each form comes up, against the others. Space gets more
    /// than twice its share; the torus, kept rare, less than a third.
    public static let weights: [Double] = (0..<sceneCount).map { $0 == space ? 2.2 : ($0 == torus ? 0.3 : 1) }
    /// Without sound, the torus is part of only one round in this many.
    public static let torusEvery = 4

    public private(set) var scene: Int
    public var locked = false
    private var changedAt: TimeInterval
    private var holdUntil: TimeInterval = 0
    private var nudgeUp = true
    /// Rounds of the clock completed, for the torus's turn.
    private var rounds = 0

    public init(scene: Int = 0, at time: TimeInterval = 0) {
        self.scene = min(Self.sceneCount - 1, max(0, scene))
        changedAt = time
    }

    private mutating func go(_ scene: Int, at time: TimeInterval) {
        guard scene != self.scene else { return }
        self.scene = scene
        changedAt = time
    }

    /// The stretch of loudness (0...1) that belongs to a lit form: wider for the forms that come up more.
    public static func range(of scene: Int) -> ClosedRange<Double> {
        let total = weights[1...].reduce(0, +)
        let before = weights[1..<max(1, min(sceneCount, scene))].reduce(0, +)
        return (before / total)...((before + weights[min(sceneCount - 1, max(1, scene))]) / total)
    }

    /// The lit form a loudness calls for.
    public static func form(for loudness: Double) -> Int {
        let level = min(0.9999, max(0, loudness))
        return (1..<sceneCount).first { level < range(of: $0).upperBound } ?? sceneCount - 1
    }

    /// The person asks for the next or previous lit form. This overrides a lock, and holds for a while.
    /// Every form can be reached this way, the rare ones too.
    public mutating func skip(_ step: Int, at time: TimeInterval) {
        let lit = Self.sceneCount - 1
        let from = scene == 0 ? (step > 0 ? 0 : 1) : scene
        go(((from - 1 + step) % lit + lit) % lit + 1, at: time)
        holdUntil = time + Self.holdAfterSkip
    }

    /// A new song has its own form. A song that would have had the torus gets Space.
    public mutating func songChanged(to scene: Int, at time: TimeInterval) {
        guard !locked, time >= holdUntil else { return }
        let form = min(Self.sceneCount - 1, max(1, scene))
        go(form == Self.torus ? Self.space : form, at: time)
    }

    /// Call every frame. `loudness` is 0...1 when the music can be heard, nil when there is no sound
    /// to go by; `silent` means it can be heard and has gone quiet.
    public mutating func update(at time: TimeInterval, loudness: Double?, silent: Bool) {
        guard !locked, time >= holdUntil else { return }
        guard let loudness else {
            // No sound to follow: climb through the forms on a clock, then fall back into the dark.
            // Each form stays in proportion to its weight, and the torus is skipped on most rounds.
            guard time - changedAt >= Self.clockStep * max(0.5, Self.weights[scene]) else { return }
            var next = (scene + 1) % Self.sceneCount
            if next == Self.torus && rounds % Self.torusEvery != Self.torusEvery - 1 { next = (next + 1) % Self.sceneCount }
            if next == 0 { rounds += 1 }
            go(next, at: time)
            return
        }
        if silent {
            go(0, at: time)
            return
        }
        let wanted = Self.form(for: loudness)
        if scene == 0 {
            go(wanted, at: time)                                   // sound is back: leave the dark at once
            return
        }
        let waited = time - changedAt
        // Move only when the loudness is clearly inside another form's range, not hovering on the edge.
        let own = Self.range(of: scene)
        let margin = 0.25 / Double(Self.sceneCount - 1)
        let outside = max(own.lowerBound - loudness, loudness - own.upperBound)
        if wanted != scene, outside > margin, waited >= Self.dwell {
            go(wanted, at: time)
        } else if waited >= Self.restless {
            // Too long on one form: step to a neighbour, passing over the torus.
            var neighbour = scene + (nudgeUp ? 1 : -1)
            if neighbour == Self.torus { neighbour += nudgeUp ? 1 : -1 }
            nudgeUp.toggle()
            neighbour = min(Self.sceneCount - 1, max(1, neighbour))
            go(neighbour == scene ? max(1, scene - 1) : neighbour, at: time)
        }
    }
}

/// The change from one form to the next. One change at a time: a new target that arrives while a
/// change is under way waits for it to finish, so the picture never jumps part-way through.
public struct TripCut: Equatable, Sendable {
    /// How long a change takes.
    public static let seconds = 2.6

    public private(set) var showing: Int
    public private(set) var coming: Int
    /// 0 when nothing is changing; otherwise how far the change has gone, up to 1.
    public private(set) var progress = 0.0
    public private(set) var cutting = false

    public init(showing: Int) {
        self.showing = showing
        coming = showing
    }

    /// The form the picture is, or is becoming.
    public var shown: Int { cutting ? coming : showing }

    public mutating func update(target: Int, dt: Double) {
        if cutting {
            progress = min(1, progress + max(0, dt) / Self.seconds)
            if progress >= 1 {
                showing = coming
                progress = 0
                cutting = false
            }
        } else if target != showing {
            coming = target
            cutting = true
            progress = 0
        }
    }
}
