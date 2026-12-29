import Foundation

/// One finished transcript. Never changed after it is written: a new pass writes a new file, and corrections are kept apart.
public struct Transcript: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public enum Flag: String, Codable, Sendable {
            /// Several people spoke at once during some of it, so the speaker is partly a guess.
            case overlap
            /// Possibly the others' voices from the speakers, picked up by the microphone.
            case echo
            /// Far from any moment at which this person was heard, and only given to them because nobody else was. Not used to find a name.
            case far
        }
        public var id: Int
        /// `mic` or `remote`.
        public var track: String
        /// `you`, or `s1`, `s2`… in order of appearance. The numbers mean nothing outside this file. Nil if unknown.
        public var speaker: String?
        public var start: Double
        public var end: Double
        /// `en`, `ru`, `mixed`, or nil when there are no letters. Decided by the alphabet.
        public var language: String?
        public var text: String
        public var flags: [Flag]?
    }

    public var recording: String
    public var revision: Int
    public var job: String
    /// The exact versions of all models that took part.
    public var models: String
    public var speech: SpeechDecision?
    public var createdAt: Date
    public var duration: Double
    /// Parts of the recording may be missing. `warnings` says why.
    public var partial: Bool
    public var warnings: [String]
    public var lines: [Line]

    public init(
        recording: String, revision: Int, job: String, models: String, speech: SpeechDecision? = nil, createdAt: Date, duration: Double,
        partial: Bool,
        warnings: [String], lines: [Line]
    ) {
        self.recording = recording
        self.revision = revision
        self.job = job
        self.models = models
        self.speech = speech
        self.createdAt = createdAt
        self.duration = duration
        self.partial = partial
        self.warnings = warnings
        self.lines = lines
    }

    /// Checked before a result is accepted, because it comes from another program.
    public var isSound: Bool {
        revision > 0 && (0...1_000_000).contains(duration) && Set(lines.map(\.id)).count == lines.count
            && lines.allSatisfy {
                ["mic", "remote"].contains($0.track) && $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.start <= $0.end
                    && $0.end <= duration + 1 && !$0.text.isEmpty
            }
    }

    /// `names` are the people the user named, by speaker.
    public static func name(_ speaker: String?, _ names: [String: String] = [:]) -> String {
        guard let speaker else { return "Unknown" }
        if let name = names[speaker] { return name }
        return speaker == "you" ? "You" : "Speaker " + speaker.dropFirst()
    }

    /// 2 for `s2`, nil for you.
    public static func number(_ speaker: String) -> Int? { speaker.hasPrefix("s") ? Int(speaker.dropFirst()) : nil }

    public static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    /// The lines grouped as people read them: one block per turn, with the time of day and the time from the start.
    /// `translations` are shown below each block, by line.
    public func markdown(_ m: Recording, _ names: [String: String] = [:], _ translations: [Int: String] = [:]) -> String {
        let day = Date.FormatStyle(date: .complete, time: .shortened, timeZone: TimeZone(identifier: m.timeZone) ?? .current)
        var out = "# \(m.title)\n\n\(m.startedAt.formatted(day)), \(Self.clock(duration))\n"
        if partial { out += "\n> **This transcript is not complete.** Some sound is missing.\n" }
        for w in warnings + (partial ? m.warnings : []) { out += "\n> \(w)\n" }
        if lines.isEmpty { out += "\nNo speech was found.\n" }
        return out + turns(m, names, translations)
    }

    /// Only what was said.
    func turns(_ m: Recording, _ names: [String: String], _ translations: [Int: String] = [:]) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .standard, timeZone: TimeZone(identifier: m.timeZone) ?? .current)
        var out = ""
        var last: Line?, block: [Int] = []
        func translation() -> String {
            let parts = block.compactMap { translations[$0] }
            return parts.isEmpty ? "" : "\n\n> " + parts.joined(separator: " ")
        }
        for l in lines {
            if let last, last.track == l.track, last.speaker == l.speaker, last.flags == l.flags, l.start - last.end < 30 {
                out += " " + l.text
            } else {
                out += translation()
                block = []
                // A question mark is enough: people talk over each other all the time.
                let note =
                    l.flags?.contains(.echo) == true
                    ? " (possibly an echo)" : l.flags.map { $0.contains(.overlap) || $0.contains(.far) } == true ? "?" : ""
                out +=
                    (last == nil ? "" : "\n")
                    + "\n**\(Self.name(l.speaker, names))**\(note) · \(m.startedAt.addingTimeInterval(l.start).formatted(time)) · \(Self.clock(l.start))\n\n\(l.text)"
            }
            last = l
            block.append(l.id)
        }
        return out + translation() + "\n"
    }
}

public struct TimedWord: Codable, Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public init(_ text: String, _ start: Double, _ end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public struct SpeakerTurn: Codable, Equatable, Sendable {
    public var speaker: Int
    public var start: Double
    public var end: Double
    public init(_ speaker: Int, _ start: Double, _ end: Double) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

/// Turns timed words and speaker turns into lines.
public enum LineBuilder: Sendable {
    struct Labelled: Sendable {
        var word: TimedWord
        var speaker: Int?
        var overlap: Bool
        var far = false
    }

    public static func lines(mic: [TimedWord], remote: [TimedWord], turns: [SpeakerTurn]) -> [Transcript.Line] {
        let remoteWords = label(remote, turns, near: near(turns)), numbers = numbers(remoteWords)
        var all = group(mic.map { Labelled(word: $0, speaker: 0, overlap: false) }, track: "mic") { _ in "you" }
        all += group(remoteWords, track: "remote") { speaker in speaker.flatMap { numbers[$0] } }
        all.sort { ($0.start, $0.track) < ($1.start, $1.track) }
        markEcho(&all, remote: remote)
        for i in all.indices { all[i].id = i + 1 }
        return all
    }

    /// What the speakers of a transcript are called, in the order in which they first speak.
    public static func numbers(remote: [TimedWord], turns: [SpeakerTurn]) -> [Int: String] {
        numbers(label(remote, turns, near: near(turns)))
    }
    private static func numbers(_ words: [Labelled]) -> [Int: String] {
        words.reduce(into: [:]) { all, w in
            if let speaker = w.speaker, !w.word.text.isEmpty, all[speaker] == nil { all[speaker] = "s\(all.count + 1)" }
        }
    }

    /// The lines of one live segment. `turns` are the speakers around it, whose numbers stay the same during the recording.
    public static func live(_ words: [TimedWord], track: String, turns: [SpeakerTurn], remote: [TimedWord]) -> [Transcript.Line] {
        guard track == "remote" else {
            var lines = group(words.map { Labelled(word: $0, speaker: 0, overlap: false) }, track: track) { _ in "you" }
            markEcho(&lines, remote: remote)
            return lines
        }
        return group(label(words, turns, near: 0.15), track: track) { speaker in speaker.map { "s\($0 + 1)" } }
    }

    /// How far outside of a turn a word still belongs to it, in seconds. The two models do not agree on where a word is. Measured, see
    /// docs/transcripts.md: with 0.15 many words of Parakeet had no speaker, and more than 0.5 hardly helps. Live text stays with 0.15:
    /// it is only written by GigaAM, for which more made no difference.
    /// If only one of the others spoke in the whole recording, every word is theirs.
    private static func near(_ turns: [SpeakerTurn]) -> Double { Set(turns.map(\.speaker)).count == 1 ? .infinity : usual }
    private static let usual = 0.5

    /// Who said each word. Where people talk at once nobody can tell from the time alone, so the word is marked. It stays with
    /// whoever was already talking, but only if they have not stopped since.
    static func label(_ words: [TimedWord], _ turns: [SpeakerTurn], near: Double) -> [Labelled] {
        var current: SpeakerTurn?
        return words.map { w in
            let middle = (w.start + w.end) / 2
            func shared(_ t: SpeakerTurn) -> Double { min(t.end, w.end) - max(t.start, w.start) }
            let active = turns.filter { $0.start <= middle && middle < $0.end }
            let turn: SpeakerTurn?
            var distance = 0.0
            if active.isEmpty {
                let nearest = turns.map { ($0, max($0.start - middle, middle - $0.end)) }.min { $0.1 < $1.1 }
                turn = nearest.flatMap { $0.1 <= near ? $0.0 : nil }
                distance = nearest?.1 ?? 0
            } else if let current, active.contains(current) {
                turn = current
            } else {
                turn = active.max { (shared($0), $1.speaker) < (shared($1), $0.speaker) }
            }
            current = turn
            return Labelled(
                word: w, speaker: turn?.speaker, overlap: Set(active.map(\.speaker)).count > 1, far: turn != nil && distance > usual)
        }
    }

    /// One line per sentence. A new one also begins when the speaker changes, after a pause, or when it gets very long.
    private static func group(_ words: [Labelled], track: String, _ name: (Int?) -> String?) -> [Transcript.Line] {
        var out: [Transcript.Line] = [], line: [Labelled] = []
        func flush() {
            guard let first = line.first, let last = line.last else { return }
            let text = line.map(\.word.text).joined(separator: " ")
            let flags =
                (line.contains(where: \.overlap) ? [Transcript.Line.Flag.overlap] : []) + (line.contains(where: \.far) ? [.far] : [])
            out.append(
                .init(
                    id: 0, track: track, speaker: name(first.speaker), start: first.word.start, end: max(last.word.end, first.word.start),
                    language: language(text), text: text, flags: flags.isEmpty ? nil : flags))
            line = []
        }
        for w in words where !w.word.text.isEmpty {
            if let last = line.last,
                last.speaker != w.speaker || w.word.start - last.word.end > 1.5
                    || line.count >= 60 || ".?!…".contains(last.word.text.last!)
            {
                flush()
            }
            line.append(w)
        }
        flush()
        return out
    }

    public static func language(_ text: String) -> String? {
        var latin = 0, cyrillic = 0
        for u in text.unicodeScalars where u.properties.isAlphabetic {
            if (0x400...0x52F).contains(u.value) { cyrillic += 1 } else if u.value < 0x250 { latin += 1 }
        }
        guard latin + cyrillic > 0 else { return nil }
        let share = Double(cyrillic) / Double(latin + cyrillic)
        return share > 0.85 ? "ru" : share < 0.15 ? "en" : "mixed"
    }

    static func normal(_ text: String) -> String {
        String(text.lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter || $0.isNumber })
    }

    /// Without headphones the microphone also hears the others. Such a line repeats several of their words in the same order at
    /// nearly the same time. Short answers like "yes" prove nothing, so they are never marked. Nothing is removed.
    private static func markEcho(_ lines: inout [Transcript.Line], remote: [TimedWord]) {
        for i in lines.indices where lines[i].track == "mic" {
            let mine = lines[i].text.split(separator: " ").map { normal(String($0)) }.filter { !$0.isEmpty }
            guard mine.count >= 4 else { continue }
            let theirs = remote.filter { $0.end > lines[i].start - 1 && $0.start < lines[i].end + 0.5 }.map { normal($0.text) }
            // In a short line every word counts: "we ship on Monday" may well be the answer to "we ship on Friday".
            if Double(common(mine, theirs)) >= (mine.count < 8 ? 1 : 0.75) * Double(mine.count) { lines[i].flags = [.echo] }
        }
    }

    /// Length of the longest run of words both have in the same order, with others allowed in between.
    private static func common(_ a: [String], _ b: [String]) -> Int {
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = x == y ? diagonal + 1 : max(above, row[j])
                diagonal = above
            }
        }
        return row[b.count]
    }
}
