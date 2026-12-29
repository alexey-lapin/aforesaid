import Foundation

/// One recorded call or conversation, with its audio and transcripts.
public struct Recording: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case recording, recorded
        /// The app stopped before the recording was closed. The audio up to that point is kept.
        case interrupted
        /// The user wants it gone. A crash before that is done must not bring it back.
        case discarding
    }

    /// How far the transcript is.
    public struct Processing: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable {
            case queued, running, done, failed, cancelled
            public var text: String {
                switch self {
                case .queued: "waiting"
                case .running: "being made"
                case .done: "ready"
                case .failed: "failed"
                case .cancelled: "cancelled"
                }
            }
        }
        public var state: State
        /// The newest finished transcript. It stays readable while another one is being made.
        public var revision: Int?
        public var job: String?
        public var problem: String?
        public var failures: Int?
        /// What the user chose for this one. Without it, the setting counts.
        public var choice: SpeechChoice?
        /// Decided when it is begun, so that trying again does the same.
        public var speech: SpeechDecision?
        public init(state: State, revision: Int? = nil, choice: SpeechChoice? = nil) {
            self.choice = choice
            self.state = state
            self.revision = revision
        }
    }

    public enum TitleSource: String, Codable, Sendable { case app, summary }

    public var id: String
    public var title: String
    /// Who made it up. Nil is the user, whose title nobody else replaces.
    public var titleFrom: TitleSource?
    public var app: String
    public var startedAt: Date
    public var endedAt: Date?
    public var timeZone: String
    public var state: State
    public var stoppedBecause: String?
    /// True once real sound was recorded on that track.
    public var heardMic = false
    public var heardRemote = false
    public var warnings: [String] = []
    /// Recording stopped or lost sound because of an error, so something is missing.
    public var incomplete: Bool?
    /// The names of the apps that were recorded besides the microphone.
    public var sources: [String]?
    public var transcript: Processing?
    /// The user wants this sound to stay, however old it is.
    public var keepOriginals: Bool?
    public var keepMerged: Bool?
    /// Set right before the two original tracks are deleted. The merged file may stay.
    public var originalsDeletedAt: Date?
    /// Set right before the last sound is deleted. The transcript stays. Never without the date above.
    public var audioDeletedAt: Date?

    public var seconds: Double? { endedAt.map { $0.timeIntervalSince(startedAt) } }
}

/// Changes only what is named.
public struct RecordingChange: Codable, Sendable {
    public var title: String?
    /// The one that the user saw when deciding, if that matters.
    public var titleBefore: String?
    public var keepOriginals: Bool?
    public var keepMerged: Bool?
    public init(title: String? = nil, titleBefore: String? = nil, keepOriginals: Bool? = nil, keepMerged: Bool? = nil) {
        self.title = title
        self.titleBefore = titleBefore
        self.keepOriginals = keepOriginals
        self.keepMerged = keepMerged
    }
}

extension Recording {
    public mutating func apply(_ change: RecordingChange) throws {
        if let text = change.title {
            guard change.titleBefore == nil || change.titleBefore == title else {
                throw StorageError("The title was changed in the meantime. Nothing was changed now.")
            }
            let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !clean.isEmpty, clean.count <= 200 else { throw StorageError("A title needs 1 to 200 characters.") }
            title = clean
            titleFrom = nil
        }
        keepOriginals = change.keepOriginals ?? keepOriginals
        keepMerged = change.keepMerged ?? keepMerged
    }
}
