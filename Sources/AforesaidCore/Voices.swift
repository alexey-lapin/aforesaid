import Foundation

/// How the speakers of one transcript sound, as numbers that can be compared. Kept inside the recording, also for speakers without a name.
public struct Voices: Codable, Equatable, Sendable {
    public struct Voice: Codable, Equatable, Sendable {
        public var vector: [Float]
        /// Where this speaker is heard alone, for listening to them.
        public var start: Double
        public var end: Double
        public init(vector: [Float], start: Double, end: Double) {
            self.vector = vector
            self.start = start
            self.end = end
        }
    }
    public var version = 1
    public var revision: Int
    /// Vectors of different models cannot be compared.
    public var model: String
    public var voices: [String: Voice]

    public init(revision: Int, model: String, voices: [String: Voice]) {
        self.revision = revision
        self.model = model
        self.voices = voices
    }

    var isSound: Bool {
        voices.values.allSatisfy { v in
            !v.vector.isEmpty && v.vector.allSatisfy(\.isFinite) && v.vector.contains { $0 != 0 } && v.start.isFinite && v.end.isFinite
                && 0 <= v.start && v.start < v.end
        }
    }
}

/// Picks the sound that shows a voice best.
public enum VoiceSpans {
    /// Shorter pieces are mostly "yes" and "mhm".
    static let shortest = 0.75
    /// More sound than this does not help.
    static let wanted = 10.0
    /// With less, any voice could look like another one.
    static let needed = 5.0

    /// For each speaker, the longest times in which nobody else speaks. `there` is where sound exists.
    public static func choose(_ turns: [SpeakerTurn], there: [ClosedRange<Double>]) -> [Int: [ClosedRange<Double>]] {
        let ordered = turns.sorted { $0.start < $1.start }
        var alone: [Int: [ClosedRange<Double>]] = [:]
        // Between two neighbouring edges nothing changes.
        let edges = Set(ordered.flatMap { [$0.start, $0.end] } + there.flatMap { [$0.lowerBound, $0.upperBound] }).sorted()
        var next = 0, active: [SpeakerTurn] = [], room = 0
        for (a, b) in zip(edges, edges.dropFirst()) {
            while next < ordered.count, ordered[next].start <= a {
                active.append(ordered[next])
                next += 1
            }
            active.removeAll { $0.end <= a }
            while room < there.count, there[room].upperBound <= a { room += 1 }
            guard room < there.count, there[room].lowerBound <= a, let who = active.first?.speaker, active.allSatisfy({ $0.speaker == who })
            else { continue }
            if let last = alone[who]?.last, last.upperBound == a, there[room].lowerBound < a {
                alone[who]![alone[who]!.count - 1] = last.lowerBound...b
            } else {
                alone[who, default: []].append(a...b)
            }
        }
        return alone.compactMapValues { all in
            var out: [ClosedRange<Double>] = [], sum = 0.0
            for r in all.filter({ $0.upperBound - $0.lowerBound >= shortest })
                .sorted(by: { $0.upperBound - $0.lowerBound > $1.upperBound - $1.lowerBound }) where sum < wanted
            {
                let length = min(r.upperBound - r.lowerBound, wanted - sum)
                out.append(r.lowerBound...(r.lowerBound + length))
                sum += length
            }
            return sum >= needed ? out : nil
        }
    }
}

/// Says whose voice it could be. Only ever a question to the user. The limits were measured with engine/voices.py.
enum VoiceMatch {
    static let enough: Float = 0.5
    /// How much better the best must be than the second, so that two similar voices give no name.
    static let margin: Float = 0.05
    /// Newer recordings show better how somebody sounds now, and more of them only take time to read.
    static let perPerson = 3

    static func best(_ voice: [Float], among known: [String: [[Float]]], not: Set<String>) -> String? {
        let voice = unit(voice)
        let order = known.filter { !not.contains($0.key) }.map { person, all in
            (person: person, likeness: zip(voice, unit(sum(all.map(unit)))).reduce(0) { $0 + $1.0 * $1.1 })
        }.sorted { ($0.likeness, $0.person) > ($1.likeness, $1.person) }
        guard let first = order.first, first.likeness >= enough, order.count < 2 || first.likeness - order[1].likeness >= margin else {
            return nil
        }
        return first.person
    }

    private static func sum(_ all: [[Float]]) -> [Float] {
        all.dropFirst().reduce(all.first ?? []) { zip($0, $1).map(+) }
    }
    private static func unit(_ v: [Float]) -> [Float] {
        let length = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? v.map { $0 / length } : v
    }
}

extension Store {
    private func voiceFile(_ id: String, _ revision: Int) -> URL { folder(id).appendingPathComponent("voices/\(revision).json") }

    /// Nil if there are none. Older recordings have none, and everything works without them.
    func voices(_ id: String, _ revision: Int) -> Voices? {
        guard let data = try? Data(contentsOf: voiceFile(id, revision)), let v = try? JSON.decoder.decode(Voices.self, from: data),
            v.isSound
        else { return nil }
        return v
    }

    /// Checks what the engine measured and moves it beside its transcript.
    public func publishVoices(_ result: URL, recording id: String, revision: Int) throws {
        let v = try JSON.decoder.decode(Voices.self, from: Data(contentsOf: result))
        guard v.isSound, v.revision == revision else { throw StorageError("The transcription program gave invalid voices.") }
        let file = voiceFile(id, revision)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try write(v, to: file)
    }

    /// The newest voices of everyone whom the user has named. A voice that was only guessed is not among them.
    /// Reads whole transcripts, but only as many as are needed.
    func knownVoices(model: String? = nil, without: String? = nil, where fits: (Recording) -> Bool = { _ in true }) throws
        -> [String: [(recording: String, voice: Voices.Voice)]]
    {
        let people = people()
        var out: [String: [(recording: String, voice: Voices.Voice)]] = [:]
        for m in try list().sorted(by: { $0.startedAt > $1.startedAt }) where m.id != without && fits(m) {
            guard let revision = m.transcript?.revision, let namings = try? namings(m.id), let voices = voices(m.id, revision),
                model == nil || voices.model == model,
                namings.contains(where: { n in people[n.person].map { out[$0.id, default: []].count < VoiceMatch.perPerson } ?? false }),
                let who = try? identities(m.id, revision)
            else { continue }
            for (speaker, identity) in who
            where identity.source != .suggested && out[identity.person, default: []].count < VoiceMatch.perPerson {
                if let voice = voices.voices[speaker] { out[identity.person, default: []].append((m.id, voice)) }
            }
        }
        return out
    }

    /// Asks the voices of other recordings, but only once somebody is unknown.
    func byVoice(_ id: String, _ revision: Int) -> (_ speaker: String, _ not: Set<String>) -> String? {
        let voices = voices(id, revision), people = people()
        var known: [String: [[Float]]]?
        return { speaker, not in
            guard let voices, let voice = voices.voices[speaker] else { return nil }
            if known == nil {
                known = ((try? knownVoices(model: voices.model, without: id)) ?? [:]).mapValues { $0.map(\.voice.vector) }
            }
            // Somebody without a name can be the best match. Then there is nothing to suggest.
            return VoiceMatch.best(voice.vector, among: known!, not: not).flatMap { people[$0]?.name == nil ? nil : $0 }
        }
    }

    /// Part of forgetting somebody: how they sound goes too.
    func forgetVoices(of person: String, in m: Recording) throws {
        let folder = folder(m.id).appendingPathComponent("voices")
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            guard let revision = Int(file.deletingPathExtension().lastPathComponent), var all = voices(m.id, revision) else { continue }
            let theirs = try identities(m.id, revision).filter { $0.value.person == person && $0.value.source != .suggested }.keys
            if theirs.isEmpty { continue }
            for speaker in theirs { all.voices[speaker] = nil }
            try write(all, to: file)
        }
    }
}
