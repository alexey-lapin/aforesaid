import Foundation

/// What was said between two pauses. It is sent again whenever it changes, and always replaces what was there under its `id`.
public struct LiveSegment: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Still being said, so the words can change.
        case speaking
        /// The words stay, and are saved. Who said them is not known yet.
        case naming
        /// Never changes again.
        case done
    }
    public var id: String
    public var track: String
    public var state: State
    /// Everything on this track up to here has been read, or was taken for silence because no sound had arrived.
    public var end: Double
    /// How much of that was really sound. Work goes on from here after an interruption. Missing in the first files.
    public var heard: Double?
    /// Empty if it turned out not to be speech.
    public var lines: [Transcript.Line]

    public init(track: String, from: Double, end: Double, heard: Double? = nil, state: State, lines: [Transcript.Line]) {
        // Its beginning does not move while it is being said, so it also makes the numbers of the lines stable.
        let place = Int((from * 1000).rounded())
        id = "\(track)-\(place)"
        self.track = track
        self.state = state
        self.end = end
        self.heard = heard.map { min($0, end) }
        self.lines = lines
        for i in lines.indices { self.lines[i].id = (place * 2 + (track == "mic" ? 0 : 1)) * 1000 + i }
    }

    /// The program counts speakers from 1 whenever it starts. After an interruption they get new numbers, because nobody knows who is who.
    public mutating func moveSpeakers(by count: Int) {
        for i in lines.indices {
            if let s = lines[i].speaker, let number = Transcript.number(s) { lines[i].speaker = "s\(number + count)" }
        }
    }

    /// Checked before it is kept, because it comes from another program.
    public var isSound: Bool {
        ["mic", "remote"].contains(track) && end.isFinite && end >= 0 && (heard ?? 0).isFinite && (heard ?? 0) >= 0
            && lines.allSatisfy {
                $0.track == track && $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.start <= $0.end && !$0.text.isEmpty
            }
    }
}

/// All live text of one recording, in order of time.
public struct LiveText: Codable, Equatable, Sendable {
    public private(set) var segments: [LiveSegment] = []
    public init() {}

    public mutating func add(_ s: LiveSegment) {
        segments.removeAll { $0.id == s.id }
        guard !s.lines.isEmpty else { return }
        let start = s.lines[0].start
        segments.insert(s, at: (segments.lastIndex { $0.lines[0].start <= start }).map { $0 + 1 } ?? 0)
    }

    /// Where each track goes on after an interruption.
    public var resume: [String: Double] {
        Dictionary(segments.map { ($0.track, $0.heard ?? $0.end) }, uniquingKeysWith: max)
    }

    /// Whose words and numbers stay as they are. Until the speakers are known, a sentence can still be divided.
    public var doneLines: [Transcript.Line] { segments.filter { $0.state == .done }.flatMap(\.lines) }

    /// How many speakers of the others have a number.
    public var speakers: Int { segments.flatMap(\.lines).compactMap { $0.speaker.flatMap(Transcript.number) }.max() ?? 0 }

    /// An interruption leaves words that nobody will finish. They are read again.
    public mutating func dropUnfinished() { segments.removeAll { $0.state == .speaking } }
}

/// Decides which part of one track to read next and which words stay. Knows nothing about models or files.
public struct LiveTrack: Sendable {
    /// Speech between two pauses, as the speech model returns it.
    public struct Stretch: Sendable {
        public var end: Double
        public var words: [TimedWord]
        public init(end: Double, words: [TimedWord]) {
            self.end = end
            self.words = words
        }
    }
    public struct Part: Equatable, Sendable {
        public var from: Double
        public var end: Double
        public var words: [TimedWord]
    }
    public struct Result: Equatable, Sendable {
        public var fixed: [Part] = []
        public var speaking: Part?
    }

    /// Kept before speech, so that its beginning is not cut off.
    static let before = 1.0
    /// Without a pause for this long, the text is divided between two words.
    static let longest = 15.0
    /// Read at once at most, also when catching up.
    static let window = 20.0

    /// Everything before this is fixed.
    public private(set) var from: Double
    /// Shorter silence does not divide speech. One person hesitates, and pieces of a sentence are read badly. When several people
    /// share a track, short pauses are where they take turns. Measured, see docs/transcripts.md.
    public let gap: Double
    /// Silence after which a sentence is over. The model adds 0.2 s to the end of speech.
    let pause: Double

    public init(_ track: String, from: Double = 0) {
        self.from = from
        (gap, pause) = track == "mic" ? (0.7, 0.6) : (0.3, 0.45)
    }

    /// Sound has arrived for a time that was already taken for silence.
    public mutating func goBack(to time: Double) { from = min(from, time) }

    /// Where to read to, if sound is known up to `now`.
    public func until(_ now: Double) -> Double { min(now, from + Self.window) }

    /// `stretches` is the speech found between `from` and `now`. `over` means that no more sound follows for the moment.
    public mutating func read(_ stretches: [Stretch], until now: Double, over: Bool) -> Result {
        var result = Result()
        func fix(_ s: Stretch, to end: Double) {
            result.fixed.append(Part(from: from, end: end, words: s.words))
            from = end
        }
        for s in stretches.dropLast() { fix(s, to: max(s.end, from)) }
        guard let last = stretches.last else {
            // Whatever was shown here was not speech after all.
            let end = over ? now : max(from, now - Self.before)
            result.fixed.append(Part(from: from, end: end, words: []))
            from = end
            return result
        }
        if over || now - last.end >= pause - 1e-9 {
            fix(last, to: over ? now : max(last.end, from))
        } else if now - from >= Self.longest {
            // At the longest silence between two words, but not near the end, where the words are still uncertain.
            let gaps = last.words.indices.dropFirst().filter { last.words[$0].start > from + 5 && last.words[$0].start < now - 2 }
            let cut = gaps.max { a, b in
                last.words[a].start - last.words[a - 1].end < last.words[b].start - last.words[b - 1].end
            }
            if let cut {
                let middle = (last.words[cut - 1].end + last.words[cut].start) / 2
                fix(Stretch(end: middle, words: Array(last.words[..<cut])), to: middle)
                result.speaking = Part(from: from, end: now, words: Array(last.words[cut...]))
            } else if now - from >= Self.window - 0.01 {
                fix(last, to: now)
            } else {
                result.speaking = Part(from: from, end: now, words: last.words)
            }
        } else {
            result.speaking = Part(from: from, end: now, words: last.words)
        }
        return result
    }
}
