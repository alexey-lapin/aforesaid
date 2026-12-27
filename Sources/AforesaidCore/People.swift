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
    /// The first few of each model, each only once.
    static func newest(_ voices: [Voice]) -> [Voice] {
        var out: [Voice] = []
        for v in voices where !out.contains(v) && out.count(where: { $0.model == v.model }) < VoiceMatch.perPerson { out.append(v) }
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

/// Finds out who the speakers of one text are from what the user said about any text of the recording. Worked out again every time, so that
/// one guess never becomes the reason for the next, and a correction counts everywhere at once.
public enum WhoIsWho {
    /// How long two speakers of two texts must have been heard at the same time before a name is carried over.
    static let enough = 5.0
    /// How much of the time that both texts know must be the same.
    static let clear = 0.9
    /// How much of everything that each of them said. The live text may have begun late, but a few seconds never name a long talker.
    static let covered = 0.5

    /// `texts` has the lines of every text that somebody was named in, and of `revision` itself. `namings` are in the order in which the user
    /// said them; clocks can be set back. `byVoice` is asked about speakers whom nothing else explains, with the people who it is not.
    public static func identities(
        _ revision: Int?, _ texts: [Int?: [Transcript.Line]], _ namings: [Naming], _ people: [String: Person],
        byVoice: (_ speaker: String, _ not: Set<String>) -> String? = { _, _ in nil }
    ) -> [String: SpeakerIdentity] {
        let speakers = Set((texts[revision] ?? []).compactMap(\.speaker)).subtracting(["you"])
        let newest = namings.reversed().filter { people[$0.person] != nil }
        var matches: [Int?: Matches] = [:]
        for other in Set(newest.map(\.revision)) where other != revision {
            matches[other] = Matches(texts[other] ?? [], texts[revision] ?? [])
        }
        var out: [String: SpeakerIdentity] = [:]
        for speaker in speakers {
            func identity(_ person: String, _ source: SpeakerIdentity.Source) -> SpeakerIdentity {
                .init(person: people[person]!.id, name: people[person]!.name, source: source)
            }
            if let own = newest.first(where: { $0.revision == revision && $0.speaker == speaker && $0.isWrong != true }) {
                out[speaker] = identity(own.person, .confirmed)
                continue
            }
            var not: Set<String> = []
            for n in newest where out[speaker] == nil || n.isWrong == true {
                let person = people[n.person]!.id
                if n.isWrong == true {
                    // Enough that most of this speaker was in what the user meant. A "no" only speaks against what was said before it.
                    let same = n.revision == revision ? n.speaker == speaker : matches[n.revision]!.isPart(speaker, of: n.speaker)
                    if same { not.insert(person) }
                } else if n.revision != revision, !not.contains(person), let match = matches[n.revision]!.match(n.speaker, speaker) {
                    // Two people whom the user told apart are one speaker here. Nobody can say which one. An older name for the same speech
                    // was only corrected.
                    let isMixed = newest.contains { other in
                        guard other.isWrong != true, other.revision != revision, people[other.person]!.id != person,
                            matches[other.revision]!.shared(other.speaker, speaker) >= 1
                        else { return false }
                        if other.revision == n.revision { return other.speaker != n.speaker }
                        return !Matches(texts[n.revision] ?? [], texts[other.revision] ?? []).isPart(other.speaker, of: n.speaker)
                    }
                    out[speaker] = identity(person, match == .clear && !isMixed ? .carried : .suggested)
                }
            }
            if out[speaker] == nil, let person = byVoice(speaker, not), people[person] != nil {
                out[speaker] = identity(person, .suggested)
            }
        }
        return out
    }

    /// The lines of the others in which only one of them talks. Where several do, nobody can say whose time it is.
    static func alone(_ lines: [Transcript.Line]) -> [Transcript.Line] {
        lines.filter { $0.track == "remote" && $0.speaker != nil && $0.flags?.contains(.overlap) != true }
    }

    /// Which speakers of two texts talk at the same times.
    private struct Matches {
        enum Match { case clear, partly }
        private var both: [String: [String: Double]] = [:]
        /// How much of each speaker the other text knows, and how much there is.
        private var knownFirst: [String: Double] = [:], knownSecond: [String: Double] = [:]
        private var allFirst: [String: Double] = [:], allSecond: [String: Double] = [:]

        init(_ first: [Transcript.Line], _ second: [Transcript.Line]) {
            let a = Self.clean(first, &allFirst), b = Self.clean(second, &allSecond)
            let longest = b.map { $0.end - $0.start }.max() ?? 0
            var from = 0
            for line in a {
                while from < b.count, b[from].start + longest <= line.start { from += 1 }
                for other in b[from...].prefix(while: { $0.start < line.end }) {
                    let time = min(line.end, other.end) - max(line.start, other.start)
                    guard time > 0 else { continue }
                    both[line.speaker, default: [:]][other.speaker, default: 0] += time
                    knownFirst[line.speaker, default: 0] += time
                    knownSecond[other.speaker, default: 0] += time
                }
            }
        }

        /// No moment of a speaker counts twice.
        private static func clean(_ lines: [Transcript.Line], _ all: inout [String: Double]) -> [(
            speaker: String, start: Double, end: Double
        )] {
            var ends: [String: Double] = [:]
            return alone(lines).sorted { $0.start < $1.start }.compactMap { line in
                let speaker = line.speaker!
                let start = max(line.start, ends[speaker] ?? 0)
                guard line.end > start else { return nil }
                ends[speaker] = line.end
                all[speaker, default: 0] += line.end - start
                return (speaker, start, line.end)
            }.sorted { $0.start < $1.start }
        }

        func shared(_ first: String, _ second: String) -> Double { both[first]?[second] ?? 0 }

        /// Nil if they have little to do with each other. Otherwise the smaller share counts, because one of them can be two people.
        func match(_ first: String, _ second: String) -> Match? {
            let time = shared(first, second)
            guard time >= 1 else { return nil }
            let same = min(time / knownFirst[first]!, time / knownSecond[second]!)
            let ofAll = min(time / allFirst[first]!, time / allSecond[second]!)
            if time >= enough, same >= WhoIsWho.clear, ofAll >= covered { return .clear }
            return same >= 0.3 ? .partly : nil
        }

        func isPart(_ second: String, of first: String) -> Bool {
            let time = shared(first, second)
            return time > 0 && time / knownSecond[second]! >= 0.5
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
    /// When anybody was named, renamed, merged or forgotten for the last time.
    var peopleChanged: Date {
        let files = (try? FileManager.default.contentsOfDirectory(at: peopleFolder, includingPropertiesForKeys: nil)) ?? []
        return ([peopleFolder] + files).compactMap {
            try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
        }.max() ?? .distantPast
    }
    private func namingFile(_ id: String) -> URL { folder(id).appendingPathComponent("people.json") }
    private struct Namings: Codable {
        var version = 1
        var namings: [Naming] = []
        /// When people spoke who were forgotten, without saying who. No voice is kept from then, also not by a later transcript.
        var forgotten: [Speech]?
    }
    struct Speech: Codable, Equatable {
        var start: Double
        var end: Double
    }
    private func namingData(_ id: String) throws -> Namings {
        let url = namingFile(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return Namings() }
        return try JSON.decoder.decode(Namings.self, from: Data(contentsOf: url))
    }
    func forgottenSpeech(_ id: String) throws -> [Speech] { try namingData(id).forgotten ?? [] }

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

    /// To change someone. An ID from before a merge is refused, because whoever sent it has not seen whom it means now.
    public func person(_ id: String) throws -> Person { try Self.person(id, people()) }
    private static func person(_ id: String, _ people: [String: Person]) throws -> Person {
        guard let found = people[id] else { throw StorageError("There is no such person.") }
        guard found.id == id else {
            throw StorageError("This person is now the same as \(found.name ?? "somebody else"). Please look again.")
        }
        return found
    }

    /// What the user said about the speakers of this recording. Throws if the file cannot be read, so that it is never written over.
    public func namings(_ id: String) throws -> [Naming] { try namingData(id).namings }

    /// `live` is the live text if it is newer than the file.
    public func identities(
        _ id: String, _ revision: Int?, live: LiveText? = nil, byVoice: ((_ speaker: String, _ not: Set<String>) -> String?)? = nil
    ) throws -> [String: SpeakerIdentity] {
        let namings = try namings(id)
        if namings.isEmpty, byVoice == nil { return [:] }
        var texts: [Int?: [Transcript.Line]] = [:]
        for r in Set(namings.map(\.revision) + [revision]) {
            if let r {
                // An old transcript that cannot be read only means that nothing is carried over from it.
                texts[r] = r == revision ? try transcript(id, r).lines : (try? transcript(id, r).lines) ?? []
            } else {
                texts[nil] = (live ?? liveText(id)).segments.flatMap(\.lines)
            }
        }
        return WhoIsWho.identities(revision, texts, namings, people(), byVoice: byVoice ?? { _, _ in nil })
    }

    /// The names to show, without mere suggestions.
    public func names(_ id: String, _ revision: Int?, live: LiveText? = nil) throws -> [String: String] {
        try identities(id, revision, live: live).filter { $0.value.source != .suggested }.compactMapValues(\.name)
    }

    /// With everything there is to ask, also by voice. Can read many files, so not on the main thread of the app.
    public func speakers(_ id: String, live: LiveText? = nil) throws -> RecordingSpeakers {
        let m = try find(id), revision = m.transcript?.revision
        return RecordingSpeakers(
            revision: revision, live: try identities(m.id, nil, live: live),
            transcript: try revision.map { try identities(m.id, $0, live: live, byVoice: byVoice(m.id, $0)) } ?? [:])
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
            // The earlier name was wrong here, and stays wrong if the new person is forgotten.
            if let before, before.source != .suggested, before.person != person {
                all.removeAll { isThisSpeaker($0) && $0.isWrong == true && people[$0.person]?.id == before.person }
                all.append(.init(revision: change.revision, speaker: change.speaker, person: before.person, isWrong: true, at: now))
            }
            all.removeAll { isThisSpeaker($0) && ($0.isWrong != true || people[$0.person]?.id == person) }
            all.append(.init(revision: change.revision, speaker: change.speaker, person: person, at: now))
        }
        if let not = change.not {
            let person = try Self.person(not, people).id
            all.removeAll { isThisSpeaker($0) && people[$0.person]?.id == person }
            all.append(.init(revision: change.revision, speaker: change.speaker, person: person, isWrong: true, at: now))
        } else if let id = change.person {
            set(try Self.person(id, people).id)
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
        var file = try namingData(m.id)
        file.namings = all
        try write(file, to: namingFile(m.id))
        changed()
    }

    func save(_ p: Person) throws {
        try FileManager.default.createDirectory(at: peopleFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try write(p, to: personFile(p.id))
        changed()
    }

    /// In all recordings. An empty name takes it away.
    public func setName(of id: String, _ name: String) throws {
        var p = try person(id)
        p.name = name.isEmpty ? nil : try Person.checked(name)
        if let name = p.name,
            people().values.contains(where: { $0.id != id && $0.name?.compare(name, options: .caseInsensitive) == .orderedSame })
        {
            throw StorageError("Someone else is called \(name). If it is the same person, make them one.")
        }
        try save(p)
    }

    /// Two that are the same person. The first one's ID leads to the second one from now on, so no recording has to be changed.
    public func merge(_ id: String, into other: String) throws {
        guard id != other else { throw StorageError("These are the same person already.") }
        var p = try person(id)
        var survivor = try person(other)
        if survivor.name == nil, let name = p.name {
            survivor.name = name
        }
        if let voices = p.voices { survivor.voices = Person.newest((survivor.voices ?? []) + voices) }
        try save(survivor)
        p.mergedInto = survivor.id
        p.name = nil
        p.voices = nil
        try save(p)
    }

    /// The recordings lose the link too. Without the person, a link that is still there after a crash leads nowhere.
    /// `live` gives the live text, which can be newer than the file.
    public func forget(_ id: String, live: (_ recording: String) -> LiveText? = { _ in nil }) throws {
        let gone = try person(id).id, ids = Set(people().filter { $0.value.id == gone }.keys)
        let theirs = try list().map(\.id).filter { try namings($0).contains { ids.contains($0.person) } }
        // Voices first, because without the names nobody knows whose they are. If this stops halfway, it can be done again.
        for each in theirs {
            var file = try namingData(each)
            file.forgotten =
                (file.forgotten ?? []) + (try speech(of: gone, in: each, live(each))).filter { file.forgotten?.contains($0) != true }
            try write(file, to: namingFile(each))
            try removeForgottenVoices(each)
        }
        // Whoever leads to somebody else goes before them, so that after a crash nobody leads nowhere.
        var left = ids
        while !left.isEmpty {
            let targets = Set(
                try left.compactMap { try JSON.decoder.decode(Person.self, from: Data(contentsOf: personFile($0))).mergedInto })
            let first = left.subtracting(targets)
            guard !first.isEmpty else { throw StorageError("The merged people lead in a circle.") }
            for each in first { try FileManager.default.removeItem(at: personFile(each)) }
            left.subtract(first)
        }
        changed()
        for each in theirs {
            var file = try namingData(each)
            file.namings.removeAll { ids.contains($0.person) }
            try write(file, to: namingFile(each))
        }
    }

    /// When somebody speaks, as far as the user's words tell for any text of the recording. Also while others speak.
    private func speech(of person: String, in id: String, _ live: LiveText?) throws -> [Speech] {
        let live = live ?? liveText(id)
        return try ([nil] + transcripts(id).map(Optional.init)).flatMap { revision -> [Speech] in
            let lines = try revision.map { try transcript(id, $0).lines } ?? live.segments.flatMap(\.lines)
            let who = try identities(id, revision, live: live).filter { $0.value.person == person && $0.value.source != .suggested }
            return lines.filter { $0.speaker.map { who[$0] != nil } ?? false }.map { .init(start: $0.start, end: $0.end) }
        }
    }

    /// Everyone, with the recordings in which the user named them. Those with a name first.
    /// Looking for a sample of each voice can read many files, so not on the main thread of the app.
    public func peopleList(samples: Bool = false) throws -> [PersonSummary] {
        let people = people(), heard = samples ? try knownVoices(where: { $0.audioDeletedAt == nil }) : [:]
        var found: [String: [PersonSummary.Appearance]] = [:]
        for m in try list() {
            let named = ((try? namings(m.id)) ?? []).filter { $0.isWrong != true }.compactMap { people[$0.person]?.id }
            for id in Set(named) { found[id, default: []].append(.init(id: m.id, title: m.title, startedAt: m.startedAt)) }
        }
        return people.filter { $0.key == $0.value.id }.values.map { person in
            .init(
                id: person.id, name: person.name, recordings: found[person.id] ?? [],
                sample: heard[person.id]?.first.map { .init(recording: $0.recording, start: $0.voice.start, end: $0.voice.end) })
        }
        .sorted {
            guard let a = $0.name, let b = $1.name else { return $0.name != nil || $1.name == nil && $0.id < $1.id }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }
}
