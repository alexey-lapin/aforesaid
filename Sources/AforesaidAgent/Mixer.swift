import AVFoundation
import AforesaidCore

private func timeline(_ folder: URL) throws -> Timeline {
    Timeline(log: try Data(contentsOf: folder.appendingPathComponent("timing.jsonl"))) { name in
        (try? AVAudioFile(forReading: folder.appendingPathComponent(name))).map { (Int($0.length), $0.fileFormat.sampleRate) }
    }
}

/// What cannot be heard although it was recorded.
func soundProblems(_ folder: URL) -> [String] { (try? timeline(folder).problems) ?? ["timing.jsonl cannot be read."] }

/// Makes one file with everybody's voice that every browser can play. Its time is the recording's time, holes included, so a
/// line of the transcript is found at its own second. The original tracks are only read.
func mix(_ folder: URL, to output: URL) throws {
    let timeline = try timeline(folder)
    guard !timeline.spans.isEmpty else { throw StorageError("There is no audio to play.") }
    let format = AVAudioFormat(standardFormatWithSampleRate: TrackReader.rate, channels: 1)!
    let file = try AVAudioFile(
        forWriting: output,
        settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: TrackReader.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000
        ])
    defer { file.close() }
    let readers = ["mic", "remote"].map { TrackReader(timeline.stretches($0), folder) }
    let total = Int(timeline.end * TrackReader.rate), block = 48000
    for from in stride(from: 0, to: total, by: block) {
        try autoreleasepool {
            let count = min(block, total - from), buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            let samples = UnsafeMutableBufferPointer(start: buffer.floatChannelData![0], count: count)
            samples.update(repeating: 0)
            for reader in readers { try reader.add(to: samples, from: from) }
            for i in 0..<count { samples[i] = min(max(samples[i], -1), 1) }
            try file.write(from: buffer)
        }
    }
}

/// Reads one track from start to end at 48 kHz, whatever its files were recorded at.
private final class TrackReader {
    static let rate = 48000.0
    private var stretches: ArraySlice<Timeline.Span>
    private let folder: URL
    private var source: Source?

    private final class Source {
        let file: AVAudioFile
        let converter: AVAudioConverter
        var left: Int
        var failure: (any Error)?
        init(_ span: Timeline.Span, _ folder: URL) throws {
            file = try AVAudioFile(
                forReading: folder.appendingPathComponent(span.file), commonFormat: .pcmFormatFloat32, interleaved: false)
            file.framePosition = AVAudioFramePosition(span.frames.lowerBound)
            left = span.frames.count
            guard
                let c = AVAudioConverter(
                    from: file.processingFormat, to: AVAudioFormat(standardFormatWithSampleRate: TrackReader.rate, channels: 1)!)
            else { throw StorageError("\(span.file) has an unknown format.") }
            c.primeMethod = .none  // otherwise the sound moves by the length of the filter
            converter = c
        }
    }

    init(_ stretches: [Timeline.Span], _ folder: URL) {
        self.stretches = stretches[...]
        self.folder = folder
    }

    /// Adds the sound that belongs to `from` and the samples after it. Must be called in order.
    func add(to out: UnsafeMutableBufferPointer<Float>, from: Int) throws {
        while let s = stretches.first {
            let start = Int((s.start * Self.rate).rounded()), end = Int((s.end * Self.rate).rounded())
            let a = max(start, from), b = min(end, from + out.count)
            if a < b {
                let source = try self.source ?? Source(s, folder)
                self.source = source
                try pull(source, b - a, UnsafeMutableBufferPointer(rebasing: out[(a - from)..<(b - from)]))
            }
            guard end <= from + out.count else { return }
            stretches.removeFirst()
            source = nil
        }
    }

    private func pull(_ s: Source, _ count: Int, _ out: UnsafeMutableBufferPointer<Float>) throws {
        var got = 0
        while got < count {
            let part = AVAudioPCMBuffer(pcmFormat: s.converter.outputFormat, frameCapacity: AVAudioFrameCount(count - got))!
            var error: NSError?
            let status = s.converter.convert(to: part, error: &error) { wanted, state in
                let n = AVAudioFrameCount(min(Int(wanted), s.left))
                guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: s.file.processingFormat, frameCapacity: n) else {
                    state.pointee = .endOfStream
                    return nil
                }
                do { try s.file.read(into: b, frameCount: n) } catch { s.failure = error }
                guard s.failure == nil, b.frameLength > 0 else {
                    state.pointee = .endOfStream
                    return nil
                }
                s.left -= Int(b.frameLength)
                state.pointee = .haveData
                return b
            }
            if let error = error ?? s.failure { throw error }
            for i in 0..<Int(part.frameLength) { out[got + i] += part.floatChannelData![0][i] }
            got += Int(part.frameLength)
            // Rounding can leave the last sample or two of a stretch empty. More than that is a damaged file.
            if status == .endOfStream, s.left > 0 { throw StorageError("A sound file ends too early.") }
            if status == .endOfStream || part.frameLength == 0 { return }
        }
    }
}
