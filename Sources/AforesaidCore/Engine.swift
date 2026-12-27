import CryptoKit
import Foundation

/// What the agent asks `aforesaid-engine` to do: one JSON line on its standard input. The engine ends when that input closes,
/// so it never outlives the agent.
public struct EngineRequest: Codable, Sendable {
    public enum Work: String, Codable, Sendable { case transcribe, live, download }
    public var work: Work
    public var models: URL
    /// The rest is for `transcribe` and `live`.
    public var folder: URL?
    public var output: URL?
    /// Where `transcribe` puts how the speakers sound.
    public var voices: URL?
    public var recording: String?
    public var revision: Int?
    public var job: String?
    /// Sound is known to be missing, so the transcript cannot be complete.
    public var incomplete: Bool?
    /// Where `live` goes on after an interruption, for each track.
    public var from: [String: Double]?
    /// Only for measuring: reads a finished recording as if its sound were just arriving, but as fast as possible.
    public var replay: Bool?

    public init(
        work: Work, models: URL, folder: URL? = nil, output: URL? = nil, voices: URL? = nil, recording: String? = nil, revision: Int? = nil,
        job: String? = nil,
        incomplete: Bool? = nil, from: [String: Double]? = nil
    ) {
        self.work = work
        self.models = models
        self.folder = folder
        self.output = output
        self.voices = voices
        self.recording = recording
        self.revision = revision
        self.job = job
        self.incomplete = incomplete
        self.from = from
    }
}

/// One JSON line on the engine's standard output. The last one has `done` or `error`.
public struct EngineMessage: Codable, Equatable, Sendable {
    public var progress: Double?
    /// The transcript is complete in its file. Whatever fails after this costs only extras.
    public var written: Bool?
    public var done: Bool?
    public var error: String?
    public var live: LiveSegment?
    public init(progress: Double? = nil, written: Bool? = nil, done: Bool? = nil, error: String? = nil, live: LiveSegment? = nil) {
        self.progress = progress
        self.written = written
        self.done = done
        self.error = error
        self.live = live
    }
}

/// The model files, at the exact versions we tested.
public struct ModelFile: Sendable {
    public let path: String
    public let bytes: Int
    public let sha256: String

    /// Written into every transcript, so that it is clear what made it.
    public static let set = "gigaam-v4-rnnt@81ccbcc nemotron3-fast128@25a90f9"
    /// The layout that GigaAM's own library expects.
    public static let speechFolder = "gigaam/v4-rnnt/81ccbcc769fe4ad0f33a6da6329d144072dd095c"
    public static let speakerFolder = "nemotron-3-diarization-coreml"
    public static let voiceFolder = "speaker-diarization-coreml"
    /// Written beside every voice.
    public static let voiceSet = "wespeaker-community1@df2625a"
    private static let sources = [
        (
            voiceFolder + "/",
            "https://huggingface.co/FluidInference/speaker-diarization-coreml/resolve/df2625ac79a7ac6b65ad868fee6d80f320da4232/"
        ),
        (speechFolder + "/", "https://huggingface.co/pantafive/gigaam-v4-rnnt-mlx/resolve/81ccbcc769fe4ad0f33a6da6329d144072dd095c/"),
        // The loader wants all files in one folder. The source keeps the model itself in another one.
        (
            speakerFolder + "/Nemotron3Diarizer_fast128.mlmodelc/",
            "https://huggingface.co/FluidInference/nemotron-3-diarization-coreml/resolve/25a90f97f254428d4b30374b76af9c74fdee8327/monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/"
        ),
        (
            speakerFolder + "/Nemotron3Diarizer_fast.mlmodelc/",
            "https://huggingface.co/FluidInference/nemotron-3-diarization-coreml/resolve/25a90f97f254428d4b30374b76af9c74fdee8327/monolithic/v2/Nemotron3Diarizer_fast.mlmodelc/"
        ),
        (
            speakerFolder + "/",
            "https://huggingface.co/FluidInference/nemotron-3-diarization-coreml/resolve/25a90f97f254428d4b30374b76af9c74fdee8327/"
        )
    ]
    public var source: URL {
        let (folder, address) = Self.sources.first { path.hasPrefix($0.0) }!
        return URL(string: address + path.dropFirst(folder.count))!
    }
    /// Tells the others apart during a call, after one second instead of ten. Live text also works without it.
    public static let liveSpeakers: [ModelFile] = [
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast.mlmodelc/model.mil", bytes: 501600,
            sha256: "0ead6160e1152656f8c545b113c65d0ee3b73cb88dd96b8050039cdc58904ebf"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast.mlmodelc/coremldata.bin", bytes: 752,
            sha256: "cc3b262b0ac3028a749943bfe5b2502bd0e5d12c057b0d4d1fd2a2bbf9e4f1b2"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast.mlmodelc/analytics/coremldata.bin", bytes: 243,
            sha256: "f874278778095b9abfc07106fcbd0e877a8fd5dc34444c7a74331735b41eee68"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast.mlmodelc/weights/weight.bin", bytes: 198560128,
            sha256: "5efb213341eb1d772d662d852a9a9cf9f45372a599862e16035880742c491967")
    ]
    /// Compares voices between recordings. By pyannote, WeSpeaker and BUT Speech@FIT, converted by Fluid Inference, CC BY 4.0.
    /// Everything else also works without it.
    public static let voices: [ModelFile] = [
        ModelFile(
            path: voiceFolder + "/Embedding.mlmodelc/analytics/coremldata.bin", bytes: 243,
            sha256: "8d6706436639b53830b4dbe8aaf9c9a843f7f582d63e16f3cb8bb7c6ccd58682"),
        ModelFile(
            path: voiceFolder + "/Embedding.mlmodelc/coremldata.bin", bytes: 704,
            sha256: "4a705bac27d151d9642f37609296042a15602a42253039e0921dc9e75da7e004"),
        ModelFile(
            path: voiceFolder + "/Embedding.mlmodelc/model.mil", bytes: 78432,
            sha256: "22fa958aef72a561c21f874a07cbdcd30fdf40ee961c0bc2fb67c119273b46d3"),
        ModelFile(
            path: voiceFolder + "/Embedding.mlmodelc/weights/weight.bin", bytes: 13412288,
            sha256: "99356b2985b8d43880a657024d941d450b38820451ccff903f76ed4e52d1868b"),
        ModelFile(
            path: voiceFolder + "/FBank.mlmodelc/analytics/coremldata.bin", bytes: 243,
            sha256: "0e8bd3a8b82ac123580989f490e4d9245127c535857630b543311268accc3f0a"),
        ModelFile(
            path: voiceFolder + "/FBank.mlmodelc/coremldata.bin", bytes: 853,
            sha256: "57ac436bb0671cbb5527a339134d695f752eb77f7a18966b93c6835335595759"),
        ModelFile(
            path: voiceFolder + "/FBank.mlmodelc/model.mil", bytes: 15667,
            sha256: "27aaeb21569e81bdbe2eef87789f50a37cfea800039bd134448a9417de2f30ed"),
        ModelFile(
            path: voiceFolder + "/FBank.mlmodelc/weights/weight.bin", bytes: 1776896,
            sha256: "9e83fdd3ea78064b078069e4d9141603c61c47a27fd19e7e3142ff7476f8db36")
    ]
    /// What a transcript needs.
    public static let all: [ModelFile] = [
        ModelFile(
            path: speechFolder + "/LICENSE", bytes: 1061,
            sha256: "d02ed0afc408cb4ed5eb34b233096ad8c3db8b6751cd9385276a6725dbf92925"),
        ModelFile(
            path: speechFolder + "/SOURCE.json", bytes: 1157,
            sha256: "25aef245e85b85d13bbd0f94465c7d5d5216e626e34b711566e6c0a9f22dfc25"),
        ModelFile(
            path: speechFolder + "/gigaam.json", bytes: 37637,
            sha256: "6adfdbdb50aec1b579b1bb477caabe3c7196de90de06027ba33072596b60828f"),
        ModelFile(
            path: speechFolder + "/model.safetensors", bytes: 486273806,
            sha256: "155ff3e9a4a5e70eb460ba4f6bed5b918358aab3b484f3adafdbc5242e798a03"),
        ModelFile(
            path: speechFolder + "/vad/gigaam.json", bytes: 694,
            sha256: "086f78424cd9e2d21f16b0035fc7bf9e36b43acfe357eb5d1c3330cdbcac101d"),
        ModelFile(
            path: speechFolder + "/vad/model.safetensors", bytes: 5378188,
            sha256: "51ff7f7c3f4a8710d20513bb1512a0bdeae04419e56a9482dc3455d4f7bff8c9"),
        ModelFile(
            path: speakerFolder + "/learnable_sil_emb.bin", bytes: 2048,
            sha256: "d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast128.mlmodelc/model.mil", bytes: 502794,
            sha256: "e7c029a46d9f327bec4c47fc34e5d32ee2cec9ce596950af0c403d05146b4ead"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast128.mlmodelc/coremldata.bin", bytes: 758,
            sha256: "ebcca7245d8d774305752b9f2b79433ad1858f8a06df3b326e0ae6305d981d25"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast128.mlmodelc/analytics/coremldata.bin", bytes: 243,
            sha256: "a71e06616a3ae7bddef06ce5dfc7fe523a286e489f63a8da2fc4f1e940d560a4"),
        ModelFile(
            path: speakerFolder + "/Nemotron3Diarizer_fast128.mlmodelc/weights/weight.bin", bytes: 198590592,
            sha256: "e8c90d2d0e16787a420de6805fd5b7a95c116fac0163208b5bc4d8a9ae459ca4")
    ]

    public static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let part = try handle.read(upToCount: 1 << 22), !part.isEmpty { hasher.update(data: part) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func isPresent(in folder: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(path).path)[.size] as? Int) == bytes
    }

    public func check(in folder: URL) throws {
        guard isPresent(in: folder), try Self.hash(folder.appendingPathComponent(path)) == sha256 else {
            throw StorageError("The model file \(path) is damaged.")
        }
    }
}
