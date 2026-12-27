import Foundation

/// Into which language a recording is translated, from which moment on. The user can change it while people talk.
public struct TranslationChoice: Codable, Equatable, Sendable {
    public struct Change: Codable, Equatable, Sendable {
        /// Seconds from the start of the recording.
        public var from: Double
        /// Nil is no translation.
        public var to: String?
        public init(from: Double, to: String?) {
            self.from = from
            self.to = to
        }
    }
    public var version = 1
    public private(set) var changes: [Change]
    /// The transcript whose sentences are all translated, so that not every text has to be read when the app opens. 0 is the live text.
    public var complete: Int?

    public init(to: String?) { changes = [Change(from: 0, to: to)] }

    /// What counts now.
    public var current: String? { changes.last?.to }

    /// A sentence keeps the choice that counted when it began.
    public func target(at time: Double) -> String? { changes.last { $0.from <= time }?.to }

    /// From this moment on. Earlier sentences stay as they are.
    public mutating func change(to language: String?, from time: Double) {
        changes.removeAll { $0.from >= time }
        if current != language || changes.isEmpty { changes.append(Change(from: changes.isEmpty ? 0 : time, to: language)) }
        complete = nil
    }
}

/// One finished translation. It belongs to these exact words, so it serves the live text and every transcript that has them, and can never
/// show up beside other words.
public struct Translated: Codable, Equatable, Sendable {
    public struct Key: Hashable, Sendable {
        public var text: String
        public var to: String
        public init(_ text: String, to: String) {
            self.text = text
            self.to = to
        }
    }
    public var text: String
    public var to: String
    public var result: String
    public init(text: String, to: String, result: String) {
        self.text = text
        self.to = to
        self.result = result
    }
    var key: Key { Key(text, to: to) }
}

public struct LineTranslation: Codable, Equatable, Sendable {
    public var to: String
    public var text: String
    public init(to: String, text: String) {
        self.to = to
        self.text = text
    }
}

/// What is shown with a recording, by line.
public struct RecordingTranslations: Codable, Equatable, Sendable {
    /// The transcript that `transcript` is about.
    public var revision: Int?
    public var to: String?
    public var live: [Int: LineTranslation]
    public var transcript: [Int: LineTranslation]
    /// Sentences without a translation that should have one.
    public var left: Int
    /// More will come by itself.
    public var isWorking = false
    /// Why some are missing.
    public var problem: String?
}

public struct TranslationRequest: Codable, Sendable {
    /// Empty for no translation.
    public var to: String
    /// Whoever sent it saw a recording that was still running. A late one must not change the finished text.
    public var isLive: Bool?
    public init(to: String, isLive: Bool? = nil) {
        self.to = to
        self.isLive = isLive
    }
}

/// A language that macOS can translate into.
public struct TranslationLanguage: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// macOS has everything it needs for it, so that nothing must be downloaded.
    public var installed: Bool
    public init(id: String, name: String, installed: Bool) {
        self.id = id
        self.name = name
        self.installed = installed
    }
}

public enum Translating {
    /// The languages that the speech model writes.
    public static let sources = ["en", "ru"]

    /// Nil for an empty one, which means no translation.
    public static func checked(_ language: String) throws -> String? {
        if language.isEmpty { return nil }
        guard (2...3).contains(language.count), language.allSatisfy({ ("a"..."z").contains($0) }) else {
            throw StorageError("\(language) is not a language such as ru.")
        }
        return language
    }

    /// The language to translate a sentence from, or nil to leave it alone.
    public static func source(of line: Transcript.Line, to target: String) -> String? {
        // A single "mhm" becomes a wrong word more often than a right one, and an echo has been said by somebody else already.
        guard let language = line.language, line.flags?.contains(.echo) != true, line.text.split(separator: " ").count > 1 else {
            return nil
        }
        // With words of the target language in it, a sentence is still translated as a whole.
        let from = language != "mixed" ? language : sources.first { $0 != target } ?? "en"
        return from == target ? nil : from
    }
}

extension Store {
    private func choiceFile(_ id: String) -> URL { folder(id).appendingPathComponent("translation.json") }
    public func translatedFile(_ id: String) -> URL { folder(id).appendingPathComponent("translations.jsonl") }

    /// Nil if translation was never wanted for this recording.
    public func translationChoice(_ id: String) throws -> TranslationChoice? {
        let url = choiceFile(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSON.decoder.decode(TranslationChoice.self, from: Data(contentsOf: url))
    }
    public func save(_ choice: TranslationChoice, for id: String) throws {
        try write(choice, to: choiceFile(id))
        changed()
    }

    /// Everything translated so far. A line that a crash cut off is left out.
    public func translated(_ id: String) -> [Translated.Key: String] {
        var out: [Translated.Key: String] = [:]
        for line in ((try? Data(contentsOf: translatedFile(id))) ?? Data()).split(separator: 0x0A) {
            if let t = try? JSON.decoder.decode(Translated.self, from: line) { out[t.key] = t.result }
        }
        return out
    }

    /// What has to be translated: the transcript, or the live text as long as there is no other.
    public func textToTranslate(_ id: String) throws -> (revision: Int, lines: [Transcript.Line]) {
        guard let revision = try find(id).transcript?.revision else { return (0, liveText(id).doneLines) }
        return (revision, try transcript(id, revision).lines)
    }

    /// The translations of these lines that there are, and the lines that still need one.
    public static func match(_ lines: [Transcript.Line], _ choice: TranslationChoice, _ known: [Translated.Key: String])
        -> (found: [Int: LineTranslation], missing: [Transcript.Line])
    {
        var found: [Int: LineTranslation] = [:], missing: [Transcript.Line] = []
        for line in lines {
            guard let to = choice.target(at: line.start), Translating.source(of: line, to: to) != nil else { continue }
            if let text = known[.init(line.text, to: to)] { found[line.id] = .init(to: to, text: text) } else { missing.append(line) }
        }
        return (found, missing)
    }

    /// For showing. Reads whole files, so not on the main thread of the app.
    public func translations(_ id: String, live: LiveText? = nil) throws -> RecordingTranslations {
        let m = try find(id), revision = m.transcript?.revision
        guard let choice = try translationChoice(m.id) else {
            return RecordingTranslations(revision: revision, to: nil, live: [:], transcript: [:], left: 0)
        }
        let known = translated(m.id), spoken = Self.match((live ?? liveText(m.id)).doneLines, choice, known)
        let final = try revision.map { Self.match(try transcript(m.id, $0).lines, choice, known) }
        return RecordingTranslations(
            revision: revision, to: choice.current, live: spoken.found, transcript: final?.found ?? [:],
            left: (final ?? spoken).missing.count)
    }

    /// By line, for reading a transcript outside the app.
    public func translations(_ id: String, _ t: Transcript) throws -> [Int: String] {
        guard let choice = try translationChoice(id) else { return [:] }
        return Self.match(t.lines, choice, translated(id)).found.mapValues(\.text)
    }
}
