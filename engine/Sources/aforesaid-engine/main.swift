import AVFoundation
// Makes one transcript from one recording, then ends. The agent starts it; see EngineRequest.
import AforesaidCore
import FluidAudio
import Foundation
import GigaAM
import MLX

func say(_ message: EngineMessage) {
    let e = JSONEncoder()
    guard let data = try? e.encode(message) else { return }
    try? FileHandle.standardOutput.write(contentsOf: data + Data("\n".utf8))
}

func readTimeline(_ folder: URL) throws -> Timeline {
    Timeline(log: try Data(contentsOf: folder.appendingPathComponent("timing.jsonl"))) { name in
        (try? AVAudioFile(forReading: folder.appendingPathComponent(name))).map { (Int($0.length), $0.fileFormat.sampleRate) }
    }
}

/// Turns 16 kHz sound into words, with times from its beginning.
typealias Reader = (_ samples: [Float], _ progress: @escaping @Sendable (Double) -> Void) async throws -> [TimedWord]

func reader(_ model: SpeechModel, _ models: Models) async throws -> Reader {
    switch model {
    case .gigaam:
        let gigaam = try await models.loadSpeech()
        return { samples, progress in
            // Always look for speech first. Without that, short recordings would be read whole, silence included.
            try await gigaam.transcribe(
                samples: samples, sampleRate: 16000, segmentation: .voiceActivity(minimumPauseDuration: .milliseconds(300))
            ) { progress($0.fractionCompleted) }.words.map { TimedWord($0.text, $0.start, $0.end) }
        }
    case .parakeet:
        let parakeet = try await models.loadParakeet()
        return { samples, progress in
            // It refuses less than 0.3 s, and one short piece would cost the whole transcript.
            let length = Double(samples.count) / 16000, samples = samples + [Float](repeating: 0, count: max(0, 16000 - samples.count))
            var state = TdtDecoderState.make()
            let steps = await parakeet.transcriptionProgressStream
            let watching = Task { for try await step in steps { progress(step) } }
            defer { watching.cancel() }
            let result = try await parakeet.transcribe(samples, decoderState: &state)
            let words = buildWordTimings(from: result.tokenTimings ?? [])
            guard !words.isEmpty || result.text.allSatisfy(\.isWhitespace) else { throw StorageError("The text came without times.") }
            return words.filter { $0.startTime < length }.map { TimedWord($0.word, $0.startTime, min($0.endTime, length)) }
        }
    }
}

func words(_ track: String, _ timeline: Timeline, _ folder: URL, _ read: Reader, _ progress: @escaping @Sendable (Double) -> Void)
    async throws -> [TimedWord]
{
    let pieces = Piece.split(timeline.stretches(track)), total = pieces.reduce(0) { $0 + $1.end - $1.start }
    var out: [TimedWord] = [], done = 0.0
    for piece in pieces {
        let before = done, length = piece.end - piece.start
        out += try await read(try render(piece, from: folder)) { progress((before + $0 * length) / total) }
            .map { TimedWord($0.text, piece.start + $0.start, piece.start + $0.end) }
        done += length
    }
    // Words cannot come from a hole in the recording.
    return out.filter { timeline.covers(track, $0.start, $0.end) }
}

/// One session for the whole track, so that a speaker keeps the same number across pauses and device changes.
func turns(_ timeline: Timeline, _ folder: URL, _ diarizer: Nemotron3Diarizer, _ progress: (Double) -> Void) throws -> [SpeakerTurn] {
    let pieces = Piece.split(timeline.stretches("remote")), pause = 16000
    var starts: [Int] = [], position = 0, probabilities: [Float] = []
    for (n, piece) in pieces.enumerated() {
        let samples = try render(piece, from: folder) + [Float](repeating: 0, count: pause)
        starts.append(position)
        position += samples.count
        for i in stride(from: 0, to: samples.count, by: 5120) {
            try autoreleasepool {
                diarizer.appendAudio(Array(samples[i..<min(i + 5120, samples.count)]))
                for chunk in try diarizer.processBufferedAudio() { probabilities += chunk.probabilities }
            }
            if i % 512000 == 0 { progress((Double(n) + Double(i) / Double(samples.count)) / Double(pieces.count)) }
        }
        progress(Double(n + 1) / Double(pieces.count))
    }
    for chunk in try diarizer.finishStream() { probabilities += chunk.probabilities }
    let found = Nemotron3Diarizer.segments(probabilities: probabilities, frameCount: probabilities.count / 8)
    return zip(pieces, starts).flatMap { piece, start in
        let from = Double(start) / 16000, length = piece.end - piece.start
        return found.compactMap { s -> SpeakerTurn? in
            let a = max(Double(s.startSeconds) - from, 0), b = min(Double(s.endSeconds) - from, length)
            return b > a ? SpeakerTurn(s.speakerIndex, piece.start + a, piece.start + b) : nil
        }
    }
}

func transcribe(_ r: EngineRequest) async throws {
    guard let folder = r.folder, let output = r.output, let recording = r.recording, let revision = r.revision, let job = r.job,
        let speech = r.speech
    else { throw StorageError("The request is incomplete.") }
    let timeline = try readTimeline(folder)
    let models = Models(folder: r.models)
    var incomplete = !timeline.problems.isEmpty || timeline.spans.isEmpty || r.incomplete == true
    var warnings = timeline.problems, mic: [TimedWord] = [], remote: [TimedWord] = [], who: [SpeakerTurn] = []
    for (track, name) in [("mic", "Your microphone"), ("remote", "The others' sound")] {
        let holes = timeline.missing(track)
        guard !holes.isEmpty, !timeline.spans.isEmpty else { continue }
        let list = holes.prefix(3).map { "\(Transcript.clock($0.lowerBound)) to \(Transcript.clock($0.upperBound))" }.joined(
            separator: ", ")
        incomplete = true
        warnings.append("\(name) is missing from \(list)\(holes.count > 3 ? " and \(holes.count - 3) more times" : "").")
    }
    if timeline.spans.isEmpty {
        warnings.append("There is no audio.")
    } else {
        let gigaam = try await reader(.gigaam, models)
        mic = try await words("mic", timeline, folder, gigaam) { say(.init(progress: $0 * 0.45)) }
        let others = speech.others == .gigaam ? gigaam : try await reader(speech.others, models)
        remote = try await words("remote", timeline, folder, others) { say(.init(progress: 0.45 + $0 * 0.45)) }
        if !remote.isEmpty {
            // Text without names is still useful, so a failure here does not fail the transcript.
            do { who = try turns(timeline, folder, try await models.loadSpeakers()) { say(.init(progress: 0.9 + $0 * 0.09)) } } catch {
                warnings.append("The speakers could not be told apart: \(error.localizedDescription)")
            }
        }
    }
    if Set(who.map(\.speaker)).count >= 8 { warnings.append("There may be more than eight speakers. Some could share one number.") }
    let used = [ModelSet.gigaam] + (speech.others == .gigaam ? [] : [speech.others.files]) + [.speakers]
    let t = Transcript(
        recording: recording, revision: revision, job: job, models: used.map(\.version).joined(separator: " "), speech: speech,
        createdAt: Date(), duration: timeline.end,
        partial: incomplete, warnings: warnings, lines: LineBuilder.lines(mic: mic, remote: remote, turns: who))
    try JSON.encoder.encode(t).write(to: output, options: .atomic)
    say(.init(written: true))
    guard let file = r.voices, !who.isEmpty else { return }
    // Without this only the suggestions for names are missing, so it is no reason to warn in the transcript.
    do {
        let voices = try await voices(who, LineBuilder.numbers(remote: remote, turns: who), timeline, folder, models)
        try JSON.encoder.encode(Voices(revision: revision, model: ModelSet.voices.version, voices: voices)).write(
            to: file, options: .atomic)
    } catch { FileHandle.standardError.write(Data("No voices: \(type(of: error))\n".utf8)) }
}

guard let line = readLine(), let request = try? JSON.decoder.decode(EngineRequest.self, from: Data(line.utf8)) else {
    FileHandle.standardError.write(Data("aforesaid-engine is started by Aforesaid. Use the aforesaid command instead.\n".utf8))
    exit(64)
}
Thread.detachNewThread {
    while readLine() != nil {}
    exit(3)  // the agent is gone or has cancelled
}
// The graphics code is a file inside the app. Its path is set here, never searched for.
let program = URL(fileURLWithPath: Bundle.main.executablePath!).resolvingSymlinksInPath().deletingLastPathComponent()
let graphics = [
    program.deletingLastPathComponent().appendingPathComponent("Resources/mlx.metallib"), program.appendingPathComponent("mlx.metallib")
]
.first { FileManager.default.fileExists(atPath: $0.path) }
// A program that is still closing must not work at the same time. An optional model is no reason to keep live text waiting, so getting
// one has a lock of its own.
let sets = ModelSet.all.filter { request.sets?.contains($0.id) == true }
let lockFile = request.work == .download && sets.allSatisfy(\.isOptional) ? ".lock-optional" : ".lock"
do {
    try FileManager.default.createDirectory(at: request.models, withIntermediateDirectories: true)
    let lock = open(request.models.appendingPathComponent(lockFile).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX) == 0 else {
        throw StorageError("The models folder could not be locked: \(String(cString: strerror(errno)))")
    }
    guard let graphics else { throw StorageError("mlx.metallib is missing from the app.") }
    GPU.metallib = graphics
    switch request.work {
    case .download:
        try await Models(folder: request.models).download(sets, from: request.folder.map(ModelFolder.init), host: request.host) {
            say(.init(progress: $0))
        }
    case .transcribe: try await transcribe(request)
    case .live: try await live(request)
    }
    say(.init(done: true))
    exit(0)
} catch {
    say(.init(error: error.localizedDescription))
    exit(1)
}
