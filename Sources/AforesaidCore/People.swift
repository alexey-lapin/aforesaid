import Foundation

/// Someone who speaks in recordings. The ID never changes and is never shown. A person can lose the name and stay the same person.
public struct Person: Codable, Equatable, Sendable {
    public var version = 1
    public var id: String
    public var name: String?
    public var createdAt: Date
    /// This was the same person as another one, who took over everything.
    public var mergedInto: String?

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
}

/// Finds out who the speakers of one text are from what the user said about any text of the recording. Worked out again every time, so that
/// one guess never becomes the reason for the next, and a correction counts everywhere at once.
public enum WhoIsWho {
    /// How long two speakers of two texts must have been heard at the same time before a name is carried over.
    static let enough = 5.0
    /// And how much of both must be the same.
    static let clear = 0.9

    /// `texts` has the lines of every text that somebody was named in, and of `revision` itself.
    public static func identities(
        _ revision: Int?, _ texts: [Int?: [Transcript.Line]], _ namings: [Naming], _ people: [String: Person]
    ) -> [String: SpeakerIdentity] {
        let speakers = Set((texts[revision] ?? []).compactMap(\.speaker)).subtracting(["you"])
        let newest = namings.filter { people[$0.person] != nil }.sorted { $0.at > $1.at }
        var matches: [Int?: Matches] = [:]
        for other in Set(newest.map(\.revision)) where other != revision {
            matches[other] = Matches(texts[other] ?? [], texts[revision] ?? [])
        }
        /// 1 is clearly the same speaker, 0 clearly another one.
        func sameness(_ n: Naming, _ speaker: String) -> Double {
            n.revision == revision ? (n.speaker == speaker ? 1 : 0) : matches[n.revision]?.sameness(n.speaker, speaker) ?? 0
        }
        var out: [String: SpeakerIdentity] = [:]
        for speaker in speakers {
            func identity(_ n: Naming, _ source: SpeakerIdentity.Source) -> SpeakerIdentity {
                .init(person: people[n.person]!.id, name: people[n.person]!.name, source: source)
            }
            if let own = newest.first(where: { $0.revision == revision && $0.speaker == speaker && $0.isWrong != true }) {
                out[speaker] = identity(own, .confirmed)
                continue
            }
            let wrong = Set(newest.filter { $0.isWrong == true && sameness($0, speaker) >= 0.5 }.map { people[$0.person]!.id })
            let possible = newest.filter { $0.isWrong != true && $0.revision != revision && !wrong.contains(people[$0.person]!.id) }
                .map { ($0, sameness($0, speaker)) }
            // The newest word counts. A name that only fits partly is a question.
            if let (n, same) = possible.first(where: { $0.1 >= 0.3 }) { out[speaker] = identity(n, same >= clear ? .carried : .suggested) }
        }
        return out
    }

    /// Which speakers of two texts talk at the same times.
    private struct Matches {
        private var shared: [String: [String: Double]] = [:]
        private var ofFirst: [String: Double] = [:]
        private var ofSecond: [String: Double] = [:]

        init(_ first: [Transcript.Line], _ second: [Transcript.Line]) {
            // Where several people talk at once, nobody can say whose time it is.
            func clean(_ lines: [Transcript.Line]) -> [Transcript.Line] {
                lines.filter { $0.track == "remote" && $0.speaker != nil && $0.flags?.contains(.overlap) != true }.sorted {
                    $0.start < $1.start
                }
            }
            let a = clean(first), b = clean(second), longest = b.map { $0.end - $0.start }.max() ?? 0
            var from = 0
            for line in a {
                while from < b.count, b[from].start + longest <= line.start { from += 1 }
                for other in b[from...].prefix(while: { $0.start < line.end }) {
                    let time = min(line.end, other.end) - max(line.start, other.start)
                    guard time > 0 else { continue }
                    shared[line.speaker!, default: [:]][other.speaker!, default: 0] += time
                    ofFirst[line.speaker!, default: 0] += time
                    ofSecond[other.speaker!, default: 0] += time
                }
            }
        }

        /// The smaller share of the two, because one of them can be two people taken for one.
        func sameness(_ first: String, _ second: String) -> Double {
            guard let time = shared[first]?[second], time >= 1 else { return 0 }
            let same = min(time / ofFirst[first]!, time / ofSecond[second]!)
            return time >= WhoIsWho.enough ? same : min(same, 0.5)
        }
    }
}

extension Store {
    private var peopleFolder: URL { root.appendingPathComponent("people", isDirectory: true) }
    /// An ID comes from outside and becomes part of a path.
    private func personFile(_ id: String) throws -> URL {
        guard let id = UUID(uuidString: id) else { throw StorageError("There is no such person.") }
        return peopleFolder.appendingPathComponent(id.uuidString.lowercased() + ".json")
    }
    private func namingFile(_ id: String) -> URL { folder(id).appendingPathComponent("people.json") }
    private struct Namings: Codable {
        var version = 1
        var namings: [Naming]
    }

    /// By ID. Whoever was merged is found under the old ID too.
    public func people() -> [String: Person] {
        let files = (try? FileManager.default.contentsOfDirectory(at: peopleFolder, includingPropertiesForKeys: nil)) ?? []
        let all = files.filter { $0.pathExtension == "json" }.compactMap {
            try? JSON.decoder.decode(Person.self, from: Data(contentsOf: $0))
        }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return byID.compactMapValues { person in
            var person = person, steps = 0
            while let next = person.mergedInto {
                guard let found = byID[next], steps < 100 else { return nil }
                person = found
                steps += 1
            }
            return person
        }
    }

    public func person(_ id: String) throws -> Person {
        guard let found = people()[id] else { throw StorageError("There is no such person.") }
        return found
    }

    /// What the user said about the speakers of this recording. Throws if the file cannot be read, so that it is never written over.
    public func namings(_ id: String) throws -> [Naming] {
        let url = namingFile(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSON.decoder.decode(Namings.self, from: Data(contentsOf: url)).namings
    }

    /// `live` is the live text if it is newer than the file.
    public func identities(_ id: String, _ revision: Int?, live: LiveText? = nil) throws -> [String: SpeakerIdentity] {
        let namings = try namings(id)
        if namings.isEmpty { return [:] }
        var texts: [Int?: [Transcript.Line]] = [:]
        for r in Set(namings.map(\.revision) + [revision]) {
            if let r {
                // An old transcript that cannot be read only means that nothing is carried over from it.
                texts[r] = r == revision ? try transcript(id, r).lines : (try? transcript(id, r).lines) ?? []
            } else {
                texts[nil] = (live ?? liveText(id)).segments.flatMap(\.lines)
            }
        }
        return WhoIsWho.identities(revision, texts, namings, people())
    }

    /// The names to show, without mere suggestions.
    public func names(_ id: String, _ revision: Int?, live: LiveText? = nil) throws -> [String: String] {
        try identities(id, revision, live: live).filter { $0.value.source != .suggested }.compactMapValues(\.name)
    }

    public func speakers(_ id: String, live: LiveText? = nil) throws -> RecordingSpeakers {
        let m = try find(id)
        return RecordingSpeakers(
            live: try identities(m.id, nil, live: live),
            transcript: try m.transcript?.revision.map { try identities(m.id, $0, live: live) } ?? [:])
    }

    public func name(_ id: String, _ change: SpeakerChange, live: LiveText? = nil, at now: Date) throws {
        let m = try find(id), lines: [Transcript.Line]
        if let revision = change.revision {
            lines = try transcript(m.id, revision).lines
        } else {
            lines = (live ?? liveText(m.id)).segments.flatMap(\.lines)
        }
        guard change.speaker != "you", lines.contains(where: { $0.speaker == change.speaker }) else {
            throw StorageError("There is no such speaker to name.")
        }
        guard [change.name, change.person, change.not].compactMap(\.self).count == 1 else {
            throw StorageError("Say either who this is or who it is not.")
        }
        let people = people(), before = try identities(m.id, change.revision, live: live)[change.speaker]
        var all = try namings(m.id)
        func isThisSpeaker(_ n: Naming) -> Bool { n.revision == change.revision && n.speaker == change.speaker }
        func set(_ person: String) {
            all.removeAll { isThisSpeaker($0) && ($0.isWrong != true || people[$0.person]?.id == person) }
            all.append(.init(revision: change.revision, speaker: change.speaker, person: person, at: now))
        }
        if let not = change.not {
            guard let person = people[not]?.id else { throw StorageError("There is no such person.") }
            all.removeAll { isThisSpeaker($0) && people[$0.person]?.id == person }
            all.append(.init(revision: change.revision, speaker: change.speaker, person: person, isWrong: true, at: now))
        } else if let id = change.person {
            guard let person = people[id] else { throw StorageError("There is no such person.") }
            set(person.id)
        } else {
            let name = try Person.checked(change.name!)
            let known = people.filter { $0.key == $0.value.id && $0.value.name?.compare(name, options: .caseInsensitive) == .orderedSame }
            if let before, before.name == nil, before.source != .suggested, known.isEmpty {
                // The name was taken away before. It is still the same person, in all recordings.
                try setName(of: before.person, name)
                set(before.person)
            } else if known.count > 1 {
                throw StorageError("There are \(known.count) people called \(name). Choose one of them on the page.")
            } else if let one = known.first {
                set(one.key)
            } else {
                let new = Person(name: name, at: now)
                try save(new)
                set(new.id)
            }
        }
        try write(Namings(namings: all), to: namingFile(m.id))
        changed()
    }

    private func save(_ p: Person) throws {
        try FileManager.default.createDirectory(at: peopleFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try write(p, to: personFile(p.id))
        changed()
    }

    /// In all recordings. An empty name takes it away.
    public func setName(of id: String, _ name: String) throws {
        var p = try person(id)
        p.name = name.isEmpty ? nil : try Person.checked(name)
        try save(p)
    }

    /// Two that are the same person. The first one's ID leads to the second one from now on, so no recording has to be changed.
    public func merge(_ id: String, into other: String) throws {
        var p = try person(id)
        var survivor = try person(other)
        guard p.id != survivor.id else { throw StorageError("These are the same person already.") }
        if survivor.name == nil, let name = p.name {
            survivor.name = name
            try save(survivor)
        }
        p.mergedInto = survivor.id
        p.name = nil
        try save(p)
    }

    /// The recordings lose the link too. Without the person, a link that is still there after a crash leads nowhere.
    public func forget(_ id: String) throws {
        let gone = try person(id).id, ids = Set(people().filter { $0.value.id == gone }.keys)
        // Those who lead to this person go first, so that after a crash nobody leads nowhere.
        for each in ids.filter({ $0 != gone }) + [gone] { try FileManager.default.removeItem(at: personFile(each)) }
        changed()
        for m in try list() {
            let all = try namings(m.id), rest = all.filter { !ids.contains($0.person) }
            if rest.count != all.count { try write(Namings(namings: rest), to: namingFile(m.id)) }
        }
    }

    /// Everyone, with the recordings in which the user named them. Those with a name first.
    public func peopleList() throws -> [PersonSummary] {
        let people = people()
        var found: [String: [PersonSummary.Appearance]] = [:]
        for m in try list() {
            let named = ((try? namings(m.id)) ?? []).filter { $0.isWrong != true }.compactMap { people[$0.person]?.id }
            for id in Set(named) { found[id, default: []].append(.init(id: m.id, title: m.title, startedAt: m.startedAt)) }
        }
        return people.filter { $0.key == $0.value.id }.values.map { .init(id: $0.id, name: $0.name, recordings: found[$0.id] ?? []) }
            .sorted {
                guard let a = $0.name, let b = $1.name else { return $0.name != nil || $1.name == nil && $0.id < $1.id }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
    }
}
