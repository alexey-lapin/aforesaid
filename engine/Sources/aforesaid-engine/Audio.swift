import AVFoundation
import AforesaidCore

/// Reads one piece of a track as 16 kHz samples, with silence where nothing was recorded.
func render(_ piece: Piece, from folder: URL) throws -> [Float] {
    var out = [Float](repeating: 0, count: piece.position(piece.end))
    for span in piece.spans {
        try autoreleasepool {
            let samples = try convert(span, folder)
            let at = piece.position(span.start), room = min(piece.position(span.end), out.count) - at
            let n = min(samples.count, room)
            if n > 0 { out.replaceSubrange(at..<at + n, with: samples[..<n]) }
        }
    }
    return out
}

private func convert(_ span: Timeline.Span, _ folder: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: folder.appendingPathComponent(span.file), commonFormat: .pcmFormatFloat32, interleaved: false)
    file.framePosition = AVAudioFramePosition(span.frames.lowerBound)
    let input = file.processingFormat, target = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    guard let converter = AVAudioConverter(from: input, to: target) else { throw StorageError("\(span.file) has an unknown format.") }
    converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
    converter.primeMethod = .none  // otherwise the sound moves by the length of the filter
    var left = span.frames.count, failure: Error?, out: [Float] = []
    out.reserveCapacity(Int(Double(left) * 16000 / input.sampleRate) + 16)
    let block: AVAudioFrameCount = 1 << 16
    while true {
        let part = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: block)!
        var error: NSError?
        let status = converter.convert(to: part, error: &error) { wanted, state in
            let n = AVAudioFrameCount(min(Int(wanted), left, Int(block)))
            guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: n) else {
                state.pointee = .endOfStream
                return nil
            }
            do { try file.read(into: b, frameCount: n) } catch let e {
                failure = e
                state.pointee = .endOfStream
                return nil
            }
            guard b.frameLength > 0 else {
                state.pointee = .endOfStream
                return nil
            }
            left -= Int(b.frameLength)
            state.pointee = .haveData
            return b
        }
        if let error = error ?? failure as NSError? { throw error }
        out.append(contentsOf: UnsafeBufferPointer(start: part.floatChannelData![0], count: Int(part.frameLength)))
        if status == .endOfStream || status == .error || part.frameLength == 0 {
            let expected = Double(span.frames.count) * 16000 / input.sampleRate
            guard left == 0, Double(out.count) > expected - 320 else { throw StorageError("\(span.file) could not be read completely.") }
            return out
        }
    }
}
