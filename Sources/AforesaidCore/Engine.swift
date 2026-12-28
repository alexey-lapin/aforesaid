import Foundation

/// What the agent asks `aforesaid-engine` to do: one JSON line on its standard input. The engine ends when that input closes,
/// so it never outlives the agent.
public struct EngineRequest: Codable, Sendable {
    public enum Work: String, Codable, Sendable { case transcribe, live, download }
    public var work: Work
    public var models: URL
    /// What `download` gets, by the ID of the model set.
    public var sets: [String]?
    /// The recording. For `download`, a folder to copy the models from instead.
    public var folder: URL?
    /// Where `download` gets them, if not from Hugging Face.
    public var host: String?
    /// The rest is for `transcribe` and `live`.
    public var output: URL?
    /// Where `transcribe` puts how the speakers sound.
    public var voices: URL?
    public var recording: String?
    public var revision: Int?
    public var job: String?
    /// Sound is known to be missing, so the transcript cannot be complete.
    public var incomplete: Bool?
    /// Who writes down what for `transcribe`.
    public var speech: SpeechDecision?
    /// Where `live` goes on after an interruption, for each track.
    public var from: [String: Double]?
    /// Only for measuring: reads a finished recording as if its sound were just arriving, but as fast as possible.
    public var replay: Bool?

    public init(
        work: Work, models: URL, sets: [String]? = nil, folder: URL? = nil, host: String? = nil, output: URL? = nil, voices: URL? = nil,
        recording: String? = nil, revision: Int? = nil,
        job: String? = nil,
        incomplete: Bool? = nil, speech: SpeechDecision? = nil, from: [String: Double]? = nil
    ) {
        self.work = work
        self.models = models
        self.sets = sets
        self.speech = speech
        self.folder = folder
        self.host = host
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
