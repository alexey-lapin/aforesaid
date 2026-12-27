import Foundation

public struct SearchRequest: Codable, Equatable, Sendable {
    public var text: String
    /// The name of a person, or "you".
    public var person: String?
    public var recording: String?
    public var from: Date?
    public var to: Date?
    public var limit: Int?
    public init(
        text: String, person: String? = nil, recording: String? = nil, from: Date? = nil, to: Date? = nil, limit: Int? = nil
    ) {
        self.text = text
        self.person = person
        self.recording = recording
        self.from = from
        self.to = to
        self.limit = limit
    }
}

/// One sentence.
public struct SearchHit: Codable, Equatable, Sendable {
    public var recording: String
    public var title: String
    public var startedAt: Date
    public var timeZone: String
    /// The number of the line in its text.
    public var line: Int
    public var start: Double
    public var speaker: String
    public var text: String
    /// The found words: first and one past the last character, counted in UTF-16 as browsers do.
    public var marks: [[Int]]
    public init(
        recording: String, title: String, startedAt: Date, timeZone: String, line: Int, start: Double, speaker: String, text: String,
        marks: [[Int]]
    ) {
        self.recording = recording
        self.title = title
        self.startedAt = startedAt
        self.timeZone = timeZone
        self.line = line
        self.start = start
        self.speaker = speaker
        self.text = text
        self.marks = marks
    }
}

public struct SearchResult: Codable, Equatable, Sendable {
    public var hits: [SearchHit]
    public var more: Bool
    /// Recordings that could not be looked through yet.
    public var left: Int
    public init(hits: [SearchHit], more: Bool, left: Int) {
        self.hits = hits
        self.more = more
        self.left = left
    }
}

extension Store {
    public var indexFile: URL { root.appendingPathComponent("index.sqlite") }
    /// The text to search in, and which one it is: the newest transcript, or the live text if there is no other.
    public func searchable(_ m: Recording) -> (revision: Int?, stamp: String) {
        if let revision = m.transcript?.revision { return (revision, "transcript \(revision)") }
        let size = (try? liveFile(m.id).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return (nil, "live \(size)")
    }
    public func searchableLines(_ id: String, _ revision: Int?) throws -> [Transcript.Line] {
        try revision.map { try transcript(id, $0).lines } ?? liveText(id).segments.flatMap(\.lines)
    }
}
