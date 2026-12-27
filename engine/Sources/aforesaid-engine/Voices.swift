import AforesaidCore
import CoreML
import FluidAudio
import Foundation

/// How each speaker sounds, by the name used in the transcript. Speakers who were never heard alone for long enough are left out.
func voices(_ turns: [SpeakerTurn], _ names: [Int: String], _ timeline: Timeline, _ folder: URL, _ models: Models) async throws
    -> [String: Voices.Voice]
{
    let stretches = timeline.stretches("remote"), chosen = VoiceSpans.choose(turns, there: stretches.map { $0.start...$0.end })
    guard chosen.keys.contains(where: { names[$0] != nil }) else { return [:] }
    let embedder = try await models.loadVoices()
    var out: [String: Voices.Voice] = [:]
    for (speaker, spans) in chosen {
        guard let name = names[speaker], let longest = spans.first else { continue }
        let samples = try spans.flatMap { try render($0, of: stretches, from: folder) }
        let length = Double(samples.count) / 16000
        guard let vector = try await embedder.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: [0..<length]).first
        else { continue }
        out[name] = .init(vector: vector, start: longest.lowerBound, end: longest.upperBound)
    }
    return out
}

/// A short time, which lies within one stretch.
private func render(_ time: ClosedRange<Double>, of stretches: [Timeline.Span], from folder: URL) throws -> [Float] {
    guard var span = stretches.first(where: { $0.start <= time.lowerBound && time.upperBound <= $0.end + 0.001 }) else { return [] }
    let first = span.frames.lowerBound + Int((time.lowerBound - span.start) * span.rate)
    span.frames = first..<min(first + Int((time.upperBound - time.lowerBound) * span.rate), span.frames.upperBound)
    span.start = time.lowerBound
    span.end = time.upperBound
    return try Piece.split([span]).flatMap { try render($0, from: folder) }
}

extension Models {
    func loadVoices() async throws -> OfflineDiarizerManager {
        for file in ModelFile.voices { try file.check(in: folder) }
        func load(_ name: String, _ units: MLComputeUnits) async throws -> MLModel {
            let config = MLModelConfiguration()
            config.computeUnits = units
            return try await MLModel.load(
                contentsOf: folder.appendingPathComponent("\(ModelFile.voiceFolder)/\(name).mlmodelc"), configuration: config)
        }
        let sound = try await load("FBank", .cpuOnly), voice = try await load("Embedding", .all)
        let manager = OfflineDiarizerManager()
        // Comparing voices uses only two of the four models. The library wants something in the other places.
        manager.initialize(
            models: .init(
                segmentationModel: sound, fbankModel: sound, embeddingModel: voice, pldaRhoModel: voice, pldaPsi: [], compilationDuration: 0
            ))
        return manager
    }
}
