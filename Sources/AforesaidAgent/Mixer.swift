import AVFoundation
import AforesaidCore
import Synchronization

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

/// A tenth of a second of one voice: as recorded, and as separated again from the merged file. Energies are averages per sample.
struct ComparedSound {
    var side: Int
    var from: Double
    var original: Float
    var other: Float
    /// How much of the original is in the merged file: 1 is all, 0 is nothing.
    var share: Float
    var difference: Float
}

/// Separates the two sides of the merged file again and sets each beside its original. What the file lacks at its end counts as silence.
func compare(_ file: URL, with folder: URL, _ look: (ComparedSound) throws -> Void) throws {
    let timeline = try timeline(folder), rate = Int(TrackReader.rate), window = rate / 10
    try timeline.checkThatEverythingHasAPlace(folder)
    let sound = try AVAudioFile(forReading: file), format = sound.processingFormat
    guard format.channelCount == 2, format.sampleRate == TrackReader.rate else {
        throw StorageError("The merged sound has another format.")
    }
    let total = Int(timeline.end * TrackReader.rate)
    guard abs(Int(sound.length) - total) < window else { throw StorageError("The merged sound has another length.") }
    let readers = ["mic", "remote"].map { TrackReader(timeline.stretches($0), folder) }
    var originals = [[Float]](repeating: [Float](repeating: 0, count: rate), count: 2), merged = originals
    for from in stride(from: 0, to: total, by: rate) {
        try autoreleasepool {
            let count = min(rate, total - from)
            for side in 0...1 {
                merged[side].withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
                try originals[side].withUnsafeMutableBufferPointer {
                    $0.update(repeating: 0)
                    try readers[side].add(to: .init(rebasing: $0[..<count]), from: from)
                }
            }
            var got = 0
            while got < count, sound.framePosition < sound.length {
                let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count - got))!
                try sound.read(into: part)
                guard part.frameLength > 0 else { break }
                for side in 0...1 {
                    merged[side].withUnsafeMutableBufferPointer {
                        ($0.baseAddress! + got).update(from: part.floatChannelData![side], count: Int(part.frameLength))
                    }
                }
                got += Int(part.frameLength)
            }
            for first in stride(from: 0, to: count, by: window) {
                let range = first..<min(first + window, count)
                for side in 0...1 { try look(compared(side, range, originals, merged, from)) }
            }
        }
    }
}

private func compared(_ side: Int, _ range: Range<Int>, _ originals: [[Float]], _ merged: [[Float]], _ from: Int) -> ComparedSound {
    var energy: Float = 0, other: Float = 0, product: Float = 0, difference: Float = 0
    for i in range {
        let voice = originals[side][i], again = (merged[side][i] - otherSide * merged[1 - side][i]) / (1 - otherSide)
        energy += voice * voice
        other += originals[1 - side][i] * originals[1 - side][i]
        product += voice * again
        difference += (voice - again) * (voice - again)
    }
    let count = Float(range.count)
    return ComparedSound(
        side: side, from: Double(from + range.lowerBound) / TrackReader.rate, original: energy / count, other: other / count,
        share: energy > 0 ? product / energy : 1, difference: difference / count)
}

/// Before the originals are deleted. Throws unless both voices are in the merged file all the time.
///
/// The limits come from 18,000 pieces of speech from meetings, with the second voice up to 40 dB quieter. The format never kept less than 0.67
/// of a piece above 0.01 (-40 dB), and never less than 0.87 of twenty quieter ones together. Single quiet pieces it does leave out. So a voice
/// below 0.01 that is missing for less than two seconds is not noticed, and nothing below 0.0032 (-50 dB) is.
func compareMerged(_ file: URL, with folder: URL) throws {
    let loud: Float = 0.01 * 0.01, quiet: Float = 0.0032 * 0.0032, differs = StorageError("The merged sound differs from the originals.")
    struct Pieces {
        var count = 0
        var energy: Float = 0
        var kept: Float = 0
        var isMostlyKept: Bool { kept >= energy / 2 }
    }
    var pieces = [Pieces(), Pieces()], groups = [0, 0]
    try compare(file, with: folder) { s in
        // Sound that does not belong there counts too.
        guard s.difference <= s.original / 4 + s.other / 200 + loud / 2 else { throw differs }
        if s.original >= loud {
            guard s.share >= 0.5 else { throw differs }
        } else if s.original >= quiet {
            pieces[s.side].count += 1
            pieces[s.side].energy += s.original
            pieces[s.side].kept += s.share * s.original
            guard pieces[s.side].count == 20 else { return }
            guard pieces[s.side].isMostlyKept else { throw differs }
            pieces[s.side] = Pieces()
            groups[s.side] += 1
        }
    }
    // A few pieces at the end say little, unless they are all there is.
    for side in 0...1 where groups[side] == 0 && !pieces[side].isMostlyKept { throw differs }
}

extension Timeline {
    /// Recorded sound without a place in time is in no merged file, so then the originals are all there is.
    fileprivate func checkThatEverythingHasAPlace(_ folder: URL) throws {
        guard problems.isEmpty, !spans.isEmpty else { throw StorageError("The originals are not complete.") }
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where name.hasSuffix(".caf") && (name.hasPrefix("mic-") || name.hasPrefix("remote-")) {
            let file = try AVAudioFile(forReading: folder.appendingPathComponent(name))
            let placed = spans.filter { $0.file == name }.reduce(0) { $0 + $1.frames.count }
            guard Double(Int(file.length) - placed) < file.fileFormat.sampleRate / 10 else {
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

    /// What the converter's question for more sound shares with us. It could come from another thread, as far as the compiler knows.
    private final class Reading: Sendable {
        let state: Mutex<(left: Int, failure: (any Error)?)>
        init(left: Int) { state = Mutex((left, nil)) }
    }

    private func pull(_ s: Source, _ count: Int, _ out: UnsafeMutableBufferPointer<Float>) throws {
        let file = s.file
        var got = 0
        while got < count {
            let reading = Reading(left: s.left)
            let part = AVAudioPCMBuffer(pcmFormat: s.converter.outputFormat, frameCapacity: AVAudioFrameCount(count - got))!
            var error: NSError?
            let status = s.converter.convert(to: part, error: &error) { wanted, status in
                let n = AVAudioFrameCount(min(Int(wanted), reading.state.withLock { $0.left }))
                guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: n) else {
                    status.pointee = .endOfStream
                    return nil
                }
                do { try file.read(into: b, frameCount: n) } catch { reading.state.withLock { $0.failure = error } }
                guard reading.state.withLock({ $0.failure == nil }), b.frameLength > 0 else {
                    status.pointee = .endOfStream
                    return nil
                }
                let read = Int(b.frameLength)
                reading.state.withLock { $0.left -= read }
                status.pointee = .haveData
                return b
            }
            s.left = reading.state.withLock { $0.left }
            if let error = error ?? reading.state.withLock({ $0.failure }) { throw error }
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
