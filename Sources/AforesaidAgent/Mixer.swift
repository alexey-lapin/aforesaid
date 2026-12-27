import AVFoundation
import AforesaidCore

private func timeline(_ folder: URL) throws -> Timeline {
    Timeline(log: try Data(contentsOf: folder.appendingPathComponent("timing.jsonl"))) { name in
        (try? AVAudioFile(forReading: folder.appendingPathComponent(name))).map { (Int($0.length), $0.fileFormat.sampleRate) }
    }
}

/// What cannot be heard although it was recorded.
func soundProblems(_ folder: URL) -> [String] { (try? timeline(folder).problems) ?? ["timing.jsonl cannot be read."] }

/// How much of the other side each ear hears. You are louder on the left and the others on the right. So a listener can tell them
/// apart, and the two voices can still be calculated from the file after the originals are gone.
private let otherSide: Float = 0.5

/// Makes one file with everybody's voice that every browser can play. Its time is the recording's time, holes included, so a
/// line of the transcript is found at its own second. The original tracks are only read.
func mix(_ folder: URL, to output: URL) throws {
    let timeline = try timeline(folder)
    guard !timeline.spans.isEmpty else { throw StorageError("There is no audio to play.") }
    let format = AVAudioFormat(standardFormatWithSampleRate: TrackReader.rate, channels: 2)!
    let file = try AVAudioFile(
        forWriting: output,
        settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: TrackReader.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 96000
        ])
    defer { file.close() }
    let readers = ["mic", "remote"].map { TrackReader(timeline.stretches($0), folder) }
    let total = Int(timeline.end * TrackReader.rate), block = 48000
    for from in stride(from: 0, to: total, by: block) {
        try autoreleasepool {
            let count = min(block, total - from), buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            let sides = (0...1).map { UnsafeMutableBufferPointer(start: buffer.floatChannelData![$0], count: count) }
            for (side, reader) in zip(sides, readers) {
                side.update(repeating: 0)
                try reader.add(to: side, from: from)
            }
            let loudest = 1 + otherSide  // so that two loud voices still fit
            for i in 0..<count {
                let you = sides[0][i], others = sides[1][i]
                sides[0][i] = min(max((you + otherSide * others) / loudest, -1), 1)
                sides[1][i] = min(max((others + otherSide * you) / loudest, -1), 1)
            }
            try file.write(from: buffer)
        }
    }
}

/// Before the originals are deleted. Separates the two sides again and compares each with its original, second by second.
func compareMerged(_ file: URL, with folder: URL) throws {
    let timeline = try timeline(folder), rate = Int(TrackReader.rate)
    try timeline.checkThatEverythingHasAPlace(folder)
    let sound = try AVAudioFile(forReading: file), format = sound.processingFormat
    guard format.channelCount == 2, format.sampleRate == TrackReader.rate else {
        throw StorageError("The merged sound has another format.")
    }
    let total = Int(timeline.end * TrackReader.rate)
    guard abs(Int(sound.length) - total) < rate / 10 else { throw StorageError("The merged sound has another length.") }
    let readers = ["mic", "remote"].map { TrackReader(timeline.stretches($0), folder) }
    var originals = [[Float]](repeating: [Float](repeating: 0, count: rate), count: 2)
    for from in stride(from: 0, to: total, by: rate) {
        try autoreleasepool {
            let count = min(rate, total - from), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            while Int(b.frameLength) < count, sound.framePosition < sound.length {
                let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count) - b.frameLength)!
                try sound.read(into: part)
                guard part.frameLength > 0 else { break }
                for c in 0...1 {
                    (b.floatChannelData![c] + Int(b.frameLength)).update(from: part.floatChannelData![c], count: Int(part.frameLength))
                }
                b.frameLength += part.frameLength
            }
            let got = Int(b.frameLength)
            guard count - got < rate / 10 else { throw StorageError("The merged sound ends too early.") }
            for side in 0...1 {
                try originals[side].withUnsafeMutableBufferPointer {
                    $0.update(repeating: 0)
                    try readers[side].add(to: .init(rebasing: $0[..<count]), from: from)
                }
            }
            let energy = originals.map { $0[..<got].reduce(0) { $0 + $1 * $1 } }
            for side in 0...1 {
                let mine = b.floatChannelData![side], other = b.floatChannelData![1 - side]
                var difference: Float = 0
                for i in 0..<got {
                    let again = (mine[i] - otherSide * other[i]) / (1 - otherSide)
                    difference += (originals[side][i] - again) * (originals[side][i] - again)
                }
                // The format keeps loud sound well. What is far quieter than the other voice, or than anyone can hear, it does not keep exactly.
                let allowed = energy[side] * 0.25 + energy[1 - side] * 0.01 + Float(got) * inaudible * inaudible
                guard difference <= allowed else { throw StorageError("The merged sound differs from the originals.") }
            }
        }
    }
}
/// About 50 decibels below the loudest possible sound.
private let inaudible: Float = 0.003

extension Timeline {
    /// Recorded sound without a place in time is in no merged file, so then the originals are all there is.
    fileprivate func checkThatEverythingHasAPlace(_ folder: URL) throws {
        guard problems.isEmpty, !spans.isEmpty else { throw StorageError("The originals are not complete.") }
        for (name, all) in Dictionary(grouping: spans, by: \.file) {
            let file = try AVAudioFile(forReading: folder.appendingPathComponent(name))
            guard Int(file.length) - all.reduce(0, { $0 + $1.frames.count }) < Int(file.fileFormat.sampleRate) else {
                throw StorageError("Part of \(name) is not in the merged sound.")
            }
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
            guard status == .endOfStream || part.frameLength == 0 else { continue }
            // Rounding and the filter can leave the very end of a stretch empty. More than that is a damaged file.
            guard status != .error, s.left == 0, count - got < Int(Self.rate / 50) else {
                throw StorageError("A sound file ends too early.")
            }
            return
        }
    }
}
