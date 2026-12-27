import Foundation

/// Someone who speaks in recordings. The ID never changes and is never shown. A person can lose the name and stay the same person.
public struct Person: Codable, Equatable, Sendable {
    public var version = 1
    public var id: String
    public var name: String?
    public var createdAt: Date
    /// This was the same person as another one, who took over everything.
    public var mergedInto: String?
    /// From another Mac. Voices from recordings on this one stay in the recordings.
    public var voices: [Voice]?

    public struct Voice: Codable, Equatable, Sendable {
        /// Vectors of different models cannot be compared.
        public var model: String
        public var vector: [Float]
    }
    static let most = 20
    /// The first few of each kind, each only once.
    static func newest(_ voices: [Voice]) -> [Voice] {
        var out: [Voice] = []
        for v in voices where out.count < most && !out.contains(v) {
            if out.count(where: { $0.model == v.model && $0.vector.count == v.vector.count }) < VoiceMatch.perPerson { out.append(v) }
        }
        return out
    }

    public init(name: String?, at now: Date) {
        id = UUID().uuidString.lowercased()
        self.name = name
        createdAt = now
    }

    public static func checked(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, !name.contains(where: \.isNewline) else {
            throw StorageError("A name needs 1 to 100 characters on one line.")
        }
        return name
    }
}

/// What the user said about one speaker of one text. Kept beside the texts, which never change.
public struct Naming: Codable, Equatable, Sendable {
    /// Which transcript. Nil is the live text. Speaker numbers mean nothing outside their own text.
    public var revision: Int?
    public var speaker: String
    public var person: String
    /// The user said that this is somebody else.
    public var isWrong: Bool?
    public var at: Date

    public init(revision: Int?, speaker: String, person: String, isWrong: Bool? = nil, at: Date) {
        self.revision = revision
        self.speaker = speaker
        self.person = person
        self.isWrong = isWrong
        self.at = at
    }
}

/// Who a speaker is, as far as anyone knows.
public struct SpeakerIdentity: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// The user said so about this very text.
        case confirmed
        /// The user said so about another text of this recording, and it is clear that the same person speaks here.
        case carried
        /// Only a question to the user. Never shown as a fact.
        case suggested
    }
    public var person: String
    /// Nil for a person without a name.
    public var name: String?
    public var source: Source
}

/// Both texts that are shown.
public struct RecordingSpeakers: Codable, Equatable, Sendable {
    /// Which transcript this is about. Numbers mean somebody else in another one.
    public var revision: Int?
    public var live: [String: SpeakerIdentity]
    public var transcript: [String: SpeakerIdentity]
}

/// One of `name`, `person` and `not`.
public struct SpeakerChange: Codable, Sendable {
    public var revision: Int?
    public var speaker: String
    /// Whoever has this name, or somebody new.
    public var name: String?
    public var person: String?
    /// The person that this is not.
    public var not: String?
    public init(revision: Int?, speaker: String, name: String? = nil, person: String? = nil, not: String? = nil) {
        self.revision = revision
        self.speaker = speaker
        self.name = name
        self.person = person
        self.not = not
    }
}

public struct PersonChange: Codable, Sendable {
    /// Empty takes the name away.
    public var name: String
    public init(name: String) { self.name = name }
}
public struct MergeRequest: Codable, Sendable {
    public var into: String
    public init(into: String) { self.into = into }
}

public struct PersonSummary: Codable, Equatable, Sendable {
    public struct Appearance: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var startedAt: Date
    }
    public var id: String
    public var name: String?
    /// Newest first.
    public var recordings: [Appearance]
    /// Where they can be heard alone, if any sound with them is left.
    public var sample: Sample?
    public struct Sample: Codable, Equatable, Sendable {
        public var recording: String
        public var start: Double
        public var end: Double
    }
}
