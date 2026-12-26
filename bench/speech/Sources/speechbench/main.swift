// Runs one speech model over a test set and writes one JSON line per file.
// Usage: speechbench ENGINE MANIFEST.jsonl OUT.jsonl MODELS_DIR [LIMIT]
import AVFoundation
import FluidAudio
import Foundation
import GigaAM

struct Item: Decodable { let id: String; let path: String; let seconds: Double }

/// Final engines return the text. Live engines also report the text known after each 80 ms of audio.
protocol Engine {
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String
}

func buffer(_ samples: ArraySlice<Float>) -> AVAudioPCMBuffer {
    let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))!
    b.frameLength = AVAudioFrameCount(samples.count)
    for (i, s) in samples.enumerated() { b.floatChannelData![0][i] = s }
    return b
}

let step = 1280  // 80 ms

struct Parakeet: Engine {
    let manager: AsrManager
    let language: Language?
    init(_ version: AsrModelVersion, _ models: URL, language: Language? = nil) async throws {
        // AsrModels treats the given folder as the model's own folder.
        let loaded = try await AsrModels.downloadAndLoad(to: models.appendingPathComponent("parakeet-\(version)"), version: version)
        manager = AsrManager()
        try await manager.loadModels(loaded)
        self.language = language
    }
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String {
        var state = TdtDecoderState.make()
        return try await manager.transcribe(buffer(samples[...]), decoderState: &state, language: language).text
    }
}

struct NemotronFinal: Engine {
    let manager: UnifiedAsrManager
    init(_ models: URL) async throws {
        manager = UnifiedAsrManager(config: UnifiedConfig(family: .nemotronMultilingual(.auto)), encoderPrecision: .fp16)
        try await manager.loadModels(to: models)
    }
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String {
        try await manager.transcribe(samples)
    }
}

struct NemotronLive: Engine {
    let manager: StreamingUnifiedAsrManager
    init(_ models: URL) async throws {
        manager = StreamingUnifiedAsrManager(
            config: UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 7, family: .nemotronMultilingual(.auto)),
            encoderPrecision: .fp16)
        try await manager.loadModels(to: models)
    }
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String {
        try await manager.reset()
        for at in stride(from: 0, to: samples.count, by: step) {
            let end = min(at + step, samples.count)
            try await manager.appendAudio(buffer(samples[at..<end]))
            try await manager.processBufferedAudio()
            partial(Double(end) / 16000, await manager.getPartialTranscript())
        }
        return try await manager.finish()
    }
}

struct Nemotron35Live: Engine {
    let manager = StreamingNemotronMultilingualAsrManager()
    init(_ models: URL, chunkMs: Int) async throws {
        let shared = try await StreamingNemotronMultilingualAsrManager.downloadAndPreloadShared(
            languageCode: "auto", chunkMs: chunkMs, to: models)
        try await manager.loadFromShared(shared)
        await manager.setLanguage("auto")
    }
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String {
        await manager.reset()
        for at in stride(from: 0, to: samples.count, by: step) {
            let end = min(at + step, samples.count)
            _ = try await manager.process(samples: Array(samples[at..<end]))
            partial(Double(end) / 16000, await manager.getPartialTranscript())
        }
        return try await manager.finish()
    }
}

struct Giga: Engine {
    let transcriber: Transcriber
    let lookahead: Duration?
    init(_ model: GigaAMModel, _ models: URL, language: String? = nil, lookahead: Duration? = nil) async throws {
        let store = ModelStore(directory: models.appendingPathComponent("gigaam"))
        if !store.isDownloaded(model) { try await store.download(model) { _ in } }
        transcriber = try await Transcriber(model: model, store: store, language: language)
        self.lookahead = lookahead
    }
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String {
        guard let lookahead else { return try await transcriber.transcribe(samples: samples, sampleRate: 16000).text }
        let stream = try await transcriber.makeStream(lookahead: lookahead)
        var done = ""
        func take(_ u: StreamingUpdate) -> String {
            for w in u.finalizedWords { done += (done.isEmpty ? "" : " ") + w.text }
            return u.pendingText.isEmpty ? done : done + " " + u.pendingText
        }
        for at in stride(from: 0, to: samples.count, by: step) {
            let end = min(at + step, samples.count)
            partial(Double(end) / 16000, take(try await stream.append(samples: Array(samples[at..<end]), sampleRate: 16000)))
        }
        return take(try await stream.finish())
    }
}

/// Re-reads the current sentence with a final model every 768 ms and fixes it at the next pause. The language is decided
/// anew for each sentence. The pause rules were set before looking at any score.
struct Rolling: Engine {
    let inner: any Engine
    let vad: VadManager
    init(_ inner: any Engine, _ models: URL) async throws {
        self.inner = inner
        vad = try await VadManager(config: .default, modelDirectory: models.appendingPathComponent("vad"))
    }
    func run(_ samples: [Float], partial: (Double, String) -> Void) async throws -> String {
        let chunk = VadManager.chunkSize  // 256 ms
        var state = await vad.makeStreamState()
        var done: [String] = [], start = 0, voices: [Float] = []
        func decode(_ end: Int) async throws -> String {
            end - start < 4800 ? "" : try await inner.run(Array(samples[start..<end])) { _, _ in }
        }
        var n = 0
        for at in stride(from: 0, to: samples.count, by: chunk) {
            let end = min(at + chunk, samples.count)
            var piece = Array(samples[at..<end])
            piece += [Float](repeating: 0, count: chunk - piece.count)
            let r = try await vad.processStreamingChunk(piece, state: state)
            state = r.state
            voices.append(r.probability)
            n += 1
            let speech = voices.contains { $0 >= 0.5 }
            if !speech {  // keep half a second before speech begins
                if voices.count > 2 { voices.removeFirst(); start += chunk }
                continue
            }
            if voices.count >= 2, voices.suffix(2).allSatisfy({ $0 < 0.5 }) {  // a pause of about half a second
                done.append(try await decode(end)); start = end; voices = []
                partial(Double(end) / 16000, done.joined(separator: " "))
            } else if voices.count >= 60 {  // 15 s without a pause: cut at the quietest point of the last 5 s
                let tail = voices.count - 20
                let cut = tail + voices[tail...].enumerated().min { $0.element < $1.element }!.offset + 1
                let stop = min(start + cut * chunk, samples.count)  // the last chunk of a file can be short
                done.append(try await decode(stop)); start = stop; voices.removeFirst(cut)
                partial(Double(end) / 16000, done.joined(separator: " "))
            } else if n % 3 == 0 {
                partial(Double(end) / 16000, (done + [try await decode(end)]).joined(separator: " "))
            }
        }
        if voices.contains(where: { $0 >= 0.5 }) { done.append(try await decode(samples.count)) }
        return done.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

func makeEngine(_ name: String, _ models: URL) async throws -> any Engine {
    switch name {
    case "parakeet-ultra": return try await Parakeet(.ultra, models)
    case "parakeet-v3": return try await Parakeet(.v3, models)
    case "nemotron-final": return try await NemotronFinal(models)
    case "gigaam-v4": return try await Giga(.v4RNNT, models)
    case "gigaam-ml2": return try await Giga(.multilingualV2RNNT, models)
    case "gigaam-ml2-ruen": return try await Giga(.multilingualV2RNNT, models, language: "ru-en")
    case "gigaam-v4-rolling": return try await Rolling(try await Giga(.v4RNNT, models), models)
    case "gigaam-ml2-rolling": return try await Rolling(try await Giga(.multilingualV2RNNT, models, language: "ru-en"), models)
    case "parakeet-ultra-rolling": return try await Rolling(try await Parakeet(.ultra, models), models)
    case "nemotron-live": return try await NemotronLive(models)
    case "nemotron35-live": return try await Nemotron35Live(models, chunkMs: 1120)
    case "gigaam-v4-live": return try await Giga(.v4RNNT, models, lookahead: .milliseconds(640))
    case "gigaam-ml2-live": return try await Giga(.multilingualV2RNNT, models, language: "ru-en", lookahead: .milliseconds(640))
    default: throw CocoaError(.featureUnsupported)
    }
}

func load(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path), commonFormat: .pcmFormatFloat32, interleaved: false)
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: b)
    return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
}

func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

let args = CommandLine.arguments
guard args.count >= 5 else { log("Usage: speechbench ENGINE MANIFEST OUT MODELS_DIR [LIMIT]"); exit(2) }
let limit = args.count > 5 ? Int(args[5])! : Int.max
let items = try String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n").prefix(limit)
    .map { try JSONDecoder().decode(Item.self, from: Data($0.utf8)) }
let clock = ContinuousClock()
var t = clock.now
let engine = try await makeEngine(args[1], URL(fileURLWithPath: args[4], isDirectory: true))
if let first = items.first { _ = try await engine.run(try load(first.path)) { _, _ in } }  // warm up
log("\(args[1]): ready in \(clock.now - t)")
FileManager.default.createFile(atPath: args[3], contents: nil)
let out = FileHandle(forWritingAtPath: args[3])!
var audio = 0.0, spent = 0.0
for item in items {
    let samples = try load(item.path)
    var partials: [[Any]] = [], last = ""
    t = clock.now
    var line: [String: Any] = ["id": item.id]
    do {
        line["text"] = try await engine.run(samples) { at, text in
            if text != last { partials.append([at, text]); last = text }
        }
    } catch { line["text"] = ""; line["error"] = "\(error)" }
    let d = (clock.now - t).components
    let seconds = Double(d.seconds) + Double(d.attoseconds) / 1e18
    audio += item.seconds; spent += seconds
    line["compute"] = seconds
    line["partials"] = partials
    out.write(try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8))
}
var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
log(String(format: "%@: %d files, %.0f s audio, %.1fx real time, peak memory %.1f GB",
           args[1], items.count, audio, audio / max(spent, 0.001), Double(usage.ru_maxrss) / 1e9))
