import AVFoundation

/// The scratch noise: made by the app itself, never taken from the music player.
/// Filtered noise whose pitch and loudness follow how fast the record is being dragged.
final class ScratchSound {
    /// Shared with the audio thread. A stale read is harmless here: it is only a loudness.
    private final class Control {
        var speed: Float = 0
    }

    private let control = Control()
    private var engine: AVAudioEngine?

    /// Radians per second, signed; the audio thread lets it die away when no new value arrives.
    func drag(speed: Double) {
        control.speed = Float(max(-40, min(40, speed)))
    }

    func start() {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        let control = self.control
        var low: Float = 0, band: Float = 0, level: Float = 0
        var seed: UInt32 = 0x1234_5678
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            for frame in 0..<Int(frameCount) {
                // The drag speed fades by itself, so a held-still record goes quiet.
                control.speed *= 0.99965
                let speed = abs(control.speed)
                level += (min(1, speed / 9) - level) * 0.004
                // A resonant band-pass that opens as the record moves faster.
                let cutoff = 260 + min(1, speed / 22) * 3400
                let f = 2 * sin(Float.pi * cutoff / Float(rate))
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Float(seed >> 8) / Float(1 << 23) - 1
                low += f * band
                let high = noise - low - 0.32 * band
                band += f * high
                let sample = max(-1, min(1, band * level * 0.55))
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            self.engine = engine
        } catch {
            NSLog("Sundown: scratch sound unavailable: \(error)")
        }
    }

    func stop() {
        control.speed = 0
        guard let engine else { return }
        self.engine = nil
        // Let the tail fade before the engine goes away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { engine.stop() }
    }
}
