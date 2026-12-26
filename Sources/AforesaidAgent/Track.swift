import AforesaidCore
import AVFoundation
import CoreAudio
import Synchronization

/// Records one Core Audio device to 16-bit CAF files. A new file starts whenever the device is reopened.
/// The audio thread only copies samples. Everything else, including the disk, happens on the track's own queue.
final class Track {
    struct Level {
        var peak: Float = 0
        var buffers = 0
        /// When the last buffer arrived.
        var last = 0.0
        var heard = false
        /// Sound was heard since the device was last opened.
        var heardSinceOpen = false
    }

    let name: String
    private let folder: URL
    private let log: LineLog
    private let origin: Double
    /// Buffers waiting for the disk. More than this many (about half a minute) means the disk cannot keep up.
    private let waiting = Atomic<Int>(0)
    private let most = 3000
    private let lost = Atomic<Int>(0)
    private let queue: DispatchQueue

    private var device = AudioObjectID(0)
    private var procID: AudioDeviceIOProcID?
    private var part = 0

    // Used on `queue` only.
    private var file: AVAudioFile?
    private var fileName = ""
    private var generation = 0
    private var clock = TrackClock()
    private var level = Level()
    private var failed: String?
    /// Nothing after this moment is written. Set at once from any thread, however much is still waiting for the disk.
    private let cutoff = Mutex(Double.infinity)

    init(name: String, folder: URL, log: LineLog, origin: Double) {
        self.name = name
        self.folder = folder
        self.log = log
        self.origin = origin
        queue = DispatchQueue(label: "aforesaid.track.\(name)", qos: .userInitiated)
    }

    var isOpen: Bool { procID != nil }

    func open(_ device: AudioObjectID, format: AudioStreamBasicDescription, label: String) throws {
        close()
        let rate = format.mSampleRate
        guard rate > 0, format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
        else { throw AudioError(step: "Reading the \(name) format", status: kAudioDeviceUnsupportedFormatError) }

        part += 1
        let url = folder.appendingPathComponent(String(format: "%@-%02d.caf", name, part))
        let new = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        chmod(url.path, 0o600)
        log.write("file", ["track": name, "file": url.lastPathComponent, "rate": rate, "device": label])
        let current: Int = queue.sync {
            file = new
            fileName = url.lastPathComponent
            clock.newFile()
            level.heardSinceOpen = false
            generation += 1
            return generation
        }
        var newProc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&newProc, device, nil) { [weak self] _, input, time, _, _ in
            // Whatever is left out here shows up as a gap, because the next buffer then comes later than expected.
            guard let self else { return }
            guard time.pointee.mFlags.contains(.hostTimeValid), self.waiting.load(ordering: .relaxed) < self.most else {
                self.lost.add(1, ordering: .relaxed)
                return
            }
            guard let samples = Self.mono(input) else {
                if UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).contains(where: { $0.mDataByteSize > 0 }) { self.lost.add(1, ordering: .relaxed) }
                return
            }
            let at = Double(AudioConvertHostTimeToNanos(time.pointee.mHostTime)) / 1e9
            self.waiting.add(1, ordering: .relaxed)
            self.queue.async {
                self.write(samples, format: mono, at: at - self.origin, generation: current)
                self.waiting.subtract(1, ordering: .relaxed)
            }
        }, "Creating the \(name) reader")
        self.device = device
        procID = newProc
        do { try check(AudioDeviceStart(device, newProc), "Starting the \(name) track") } catch { close(); throw error }
    }

    /// Leaves out all sound after `end`, until this is called again with `.infinity`.
    func cut(at end: Double) { cutoff.withLock { $0 = end } }

    func close() {
        if let procID {
            AudioDeviceStop(device, procID)
            AudioDeviceDestroyIOProcID(device, procID)
        }
        procID = nil
        queue.sync { file = nil; generation += 1 }
    }

    /// Reads the levels, and resets the peak if asked, so that it describes only the time since the last call.
    func readLevel(reset: Bool = false) -> Level {
        queue.sync { defer { if reset { level.peak = 0 } }; return level }
    }

    /// Why writing stopped, if it did.
    var failure: String? { queue.sync { failed } }
    var lostBuffers: Int { lost.load(ordering: .relaxed) }

    private static func mono(_ input: UnsafePointer<AudioBufferList>) -> [Float]? {
        // One entry per channel, whether the device keeps channels mixed together or in separate buffers.
        var channels: [(start: UnsafeMutablePointer<Float>, step: Int, frames: Int)] = []
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buffer.mData, buffer.mNumberChannels > 0 else { continue }
            let step = Int(buffer.mNumberChannels), start = data.assumingMemoryBound(to: Float.self)
            let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / step
            for c in 0..<step { channels.append((start + c, step, frames)) }
        }
        guard let first = channels.first, first.frames > 0 else { return nil }
        // Two channels are a stereo pair. With more, the first one is a real microphone and the rest may be anything.
        if channels.count == 2, channels[1].frames == first.frames {
            let second = channels[1]
            return (0..<first.frames).map { (first.start[$0 * first.step] + second.start[$0 * second.step]) / 2 }
        }
        return (0..<first.frames).map { first.start[$0 * first.step] }
    }

    private func write(_ all: [Float], format: AVAudioFormat, at: Double, generation: Int) {
        let samples = all.prefix(max(0, Int(min(Double(all.count), (cutoff.withLock { $0 } - at) * format.sampleRate))))
        guard generation == self.generation, failed == nil, let file, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        do { try file.write(from: buffer) } catch {
            // Keep what is already on disk and stop at the first error.
            failed = error.localizedDescription
            self.file = nil
            log.write("write_error", ["track": name, "error": error.localizedDescription])
            return
        }
        for event in clock.add(frames: samples.count, rate: format.sampleRate, at: at) {
            switch event {
            case .anchor(let frame, let at): log.write("anchor", ["track": name, "file": fileName, "frame": frame, "at": at])
            case .gap(let from, let to): log.write("gap", ["track": name, "from": from, "to": to])
            }
        }
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        level.peak = max(level.peak, peak)
        level.buffers += 1
        level.last = at
        if peak > 0.003 { level.heard = true; level.heardSinceOpen = true }
    }
}
