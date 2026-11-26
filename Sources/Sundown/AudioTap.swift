import AudioToolbox
import CoreAudio
import Foundation
import SundownCore

/// Listens to what this Mac is playing so the trip can move with it. The sound is measured
/// as it passes (loudness and sixteen frequency bands) and nothing of it is kept or written.
/// macOS asks the person's permission the first time; without it this hears only silence.
final class AudioTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "sundown.audiotap", qos: .userInteractive)
    private let lock = NSLock()
    private var tracker = AudioLevelTracker()
    private let analyzer = SpectrumAnalyzer()
    private var pending: [Float] = []
    private var sampleRate = 48000.0

    /// The latest measurements. Safe to call from any thread.
    var levels: AudioLevels {
        lock.lock()
        defer { lock.unlock() }
        return tracker.levels
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func outputDeviceUID() -> String? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var where_ = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, 0, nil, &size, &id) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        where_ = address(kAudioDevicePropertyDeviceUID)
        guard AudioObjectGetPropertyData(id, &where_, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    /// Starts listening. Returns false where it cannot (an older macOS, or no output device).
    @discardableResult
    func start() -> Bool {
        guard #available(macOS 14.2, *), ioProc == nil, let output = Self.outputDeviceUID() else { return false }
        // A tap on everything the Mac plays, mixed to stereo, not muted, visible to this app only.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else {
            NSLog("Sundown: could not create the audio tap")
            return false
        }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var where_ = Self.address(kAudioTapPropertyFormat)
        if AudioObjectGetPropertyData(tap, &where_, 0, nil, &size, &format) == noErr, format.mSampleRate > 0 {
            sampleRate = format.mSampleRate
        }
        // The tap is read through a private device made of the output device plus the tap.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Token Heist Trip",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr else {
            NSLog("Sundown: could not create the listening device")
            stop()
            return false
        }
        let status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, queue) { [weak self] _, input, _, _, _ in
            self?.heard(input)
        }
        guard status == noErr, let ioProc, AudioDeviceStart(device, ioProc) == noErr else {
            NSLog("Sundown: could not start listening")
            stop()
            return false
        }
        return true
    }

    func stop() {
        if let ioProc, device != kAudioObjectUnknown {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
        }
        ioProc = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        device = AudioObjectID(kAudioObjectUnknown)
        if #available(macOS 14.2, *), tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    deinit { stop() }

    /// Called by Core Audio with each block of sound: mix to mono, and measure every 1024 samples.
    private func heard(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, first.mData != nil else { return }
        let channels = max(1, Int(first.mNumberChannels))
        let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        guard frames > 0 else { return }
        var mono = [Float](repeating: 0, count: frames)
        var sources = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let count = Int(buffer.mNumberChannels)
            let samples = data.assumingMemoryBound(to: Float.self)
            guard count > 0, Int(buffer.mDataByteSize) >= frames * count * MemoryLayout<Float>.size else { continue }
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<count { sum += samples[frame * count + channel] }
                mono[frame] += sum
            }
            sources += count
        }
        if sources > 1 { for frame in 0..<frames { mono[frame] /= Float(sources) } }
        pending.append(contentsOf: mono)
        let size = SpectrumAnalyzer.size
        while pending.count >= size {
            let block = Array(pending.prefix(size))
            pending.removeFirst(size / 2)      // half-overlapping blocks: about 90 measurements a second
            var sum: Float = 0
            for sample in block { sum += sample * sample }
            let rms = (sum / Float(size)).squareRoot()
            let bands = analyzer.bands(samples: block, sampleRate: sampleRate)
            lock.lock()
            tracker.feed(bands: bands, rms: rms, dt: Double(size / 2) / sampleRate)
            lock.unlock()
        }
        if pending.count > size * 8 { pending.removeAll(keepingCapacity: true) }
    }
}
