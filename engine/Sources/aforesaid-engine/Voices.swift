import AforesaidCore
import CoreML
import FluidAudio
import Foundation

/// How each speaker sounds, by the name used in the transcript. Speakers who were never heard alone for long enough are left out.
func voices(_ turns: [SpeakerTurn], _ names: [Int: String], _ timeline: Timeline, _ folder: URL, _ models: Models) async throws
    -> [String: Voices.Voice]
{
    let chosen = VoiceSpans.choose(turns, there: timeline.stretches("remote").map { $0.start...$0.end })
    guard chosen.keys.contains(where: { names[$0] != nil }) else { return [:] }
    let embedder = try await models.loadVoices()
    var out: [String: Voices.Voice] = [:]
    for (speaker, spans) in chosen {
        guard let name = names[speaker], let longest = spans.first else { continue }
        let samples = try spans.flatMap { span in
            try timeline.part("remote", from: span.lowerBound, to: span.upperBound).map { try render($0, from: folder) } ?? []
        }
        let length = Double(samples.count) / 16000
        guard length >= VoiceSpans.needed - 0.1 else { continue }
        guard let vector = try await embedder.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples), spans: [0..<length]).first
        else { continue }
        out[name] = .init(vector: vector, start: longest.lowerBound, end: longest.upperBound)
    }
    return out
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
