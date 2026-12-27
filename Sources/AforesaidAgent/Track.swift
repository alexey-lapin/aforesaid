import AVFoundation
import AforesaidCore
import CoreAudio

/// Records one Core Audio device to 16-bit CAF files. A new file starts whenever the device is reopened.
/// Opening and closing belong to the recorder; the files belong to `TrackWriter`.
final class Track {
    private let name: String
    private let folder: URL
    private let origin: Double
    private let writer: TrackWriter
    private var device = AudioObjectID(0)
    private var procID: AudioDeviceIOProcID?
    private var ring: SampleRing?
    private var lostBefore = 0
    private var part = 0

    init(name: String, folder: URL, log: LineLog, origin: Double, wishes: Wishes) {
        self.name = name
        self.folder = folder
        self.origin = origin
        writer = TrackWriter(name: name, log: log, wishes: wishes)
    }

    var isOpen: Bool { procID != nil }

    func open(_ device: AudioObjectID, format: AudioStreamBasicDescription, label: String) throws {
        close()
        let rate = format.mSampleRate
        guard rate > 0, format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            format.mBitsPerChannel == 32
        else { throw AudioError(step: "Reading the \(name) format", status: kAudioDeviceUnsupportedFormatError) }

        part += 1
        // Up to half a minute, less if the device sends very small pieces. If the disk falls further behind, sound is lost.
        let ring = SampleRing(frames: Int(rate * 30), buffers: 16384), origin = origin
        try writer.start(folder.appendingPathComponent(String(format: "%@-%02d.caf", name, part)), rate: rate, device: label, ring)
        self.ring = ring
        var newProc: AudioDeviceIOProcID?
        do {
            // Without a queue, macOS calls this directly on its audio thread. See `SampleRing.put` for what that allows.
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&newProc, device, nil) { @Sendable _, input, time, _, _ in
                    let known = time.pointee.mFlags.contains(.hostTimeValid)
                    ring.put(input, at: known ? Double(AudioConvertHostTimeToNanos(time.pointee.mHostTime)) / 1e9 - origin : nil)
                }, "Creating the \(name) reader")
            self.device = device
            procID = newProc
            try check(AudioDeviceStart(device, newProc), "Starting the \(name) track")
        } catch {
            close()
            throw error
        }
    }

    func close() {
        if let procID {
            // Fails when the device is already gone.
            attempt(Log.sound, "Stopping a device") { try check(AudioDeviceStop(device, procID), "Stop") }
            attempt(Log.sound, "Closing a device") { try check(AudioDeviceDestroyIOProcID(device, procID), "Close") }
        }
        procID = nil
        writer.finish()
        lostBefore += ring?.lost ?? 0
        ring = nil
    }

    /// Reads the levels, and resets the peak if asked, so that it describes only the time since the last call.
    func readLevel(reset: Bool = false) -> TrackWriter.Level { writer.readLevel(reset: reset) }

    /// Why writing stopped, if it did.
    var failure: String? { writer.failure }
    var lostBuffers: Int { lostBefore + (ring?.lost ?? 0) }
}

/// Writes the sound of one track to disk and notes in `timing.jsonl` where it belongs in time. An actor on a queue of its
/// own, because writing can block and must not hold up anything else.
actor TrackWriter {
    struct Level {
        var peak: Float = 0
        var buffers = 0
        /// When the last buffer arrived.
        var last = 0.0
        var heard = false
        /// Sound was heard since the device was last opened.
        var heardSinceOpen = false
    }

    private let name: String
    private let log: LineLog
    private let wishes: Wishes
    private nonisolated let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var ring: SampleRing?
    private var timer: DispatchSourceTimer?
    private var file: AVAudioFile?
    private var fileName = ""
    private var clock = TrackClock()
    private var level = Level()
    private var failed: String?

    init(name: String, log: LineLog, wishes: Wishes) {
        self.name = name
        self.log = log
        self.wishes = wishes
        queue = DispatchSerialQueue(label: "aforesaid.track.\(name)", qos: .userInitiated)
    }

    private nonisolated func sync<T: Sendable>(_ work: (isolated TrackWriter) throws -> T) rethrows -> T {
        try queue.sync { try assumeIsolated(work) }
    }

    // MARK: For the recorder

    /// Begins a new file with the sound that arrives in `ring`.
    nonisolated func start(_ url: URL, rate: Double, device: String, _ ring: SampleRing) throws {
        try sync { try $0.begin(url, rate, device, ring) }
    }

    /// Writes what is still waiting and completes the file.
    nonisolated func finish() { sync { $0.end() } }

    nonisolated func readLevel(reset: Bool) -> Level {
        sync {
            $0.drain()
            let level = $0.level
            if reset { $0.level.peak = 0 }
            return level
        }
    }

    nonisolated var failure: String? { sync { $0.failed } }

    // MARK: On the queue

    private func begin(_ url: URL, _ rate: Double, _ device: String, _ ring: SampleRing) throws {
        end()
        file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
        chmod(url.path, 0o600)
        fileName = url.lastPathComponent
        log.write("file", ["track": name, "file": fileName, "rate": rate, "device": device])
        clock.newFile()
        level.heardSinceOpen = false
        self.ring = ring
        // The audio thread must not wake anyone, so this looks for new sound by itself.
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(20))
        t.setEventHandler { @Sendable [weak self] in self?.assumeIsolated { $0.drain() } }
        t.resume()
        timer = t
    }

    private func end() {
        timer?.cancel()
        timer = nil
        while let (at, samples) = ring?.take() { write(samples, at: at) }  // nothing new arrives any more
        ring = nil
        file?.close()
        file = nil
    }

    /// Only what is there now. With a slow disk, waiting for an empty ring could hold up the recorder forever.
    private func drain() {
        for _ in 0..<(ring?.waiting ?? 0) {
            if let (at, samples) = ring?.take() { write(samples, at: at) }
        }
    }

    private func write(_ all: [Float], at: Double) {
        guard failed == nil, let file else { return }
        let format = file.processingFormat
        let samples = all.prefix(max(0, Int(min(Double(all.count), (wishes.end - at) * format.sampleRate))))
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        do { try file.write(from: buffer) } catch {
            // Keep what is already on disk and stop at the first error.
            failed = error.localizedDescription
            self.file = nil
            log.write("write_error", ["track": name, "error": error.localizedDescription])
            Log.sound.error("Writing stopped: \(Log.kind(error), privacy: .public)")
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
        if peak > 0.003 {
            level.heard = true
            level.heardSinceOpen = true
        }
    }
}
