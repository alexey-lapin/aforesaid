import Foundation
import Testing

@testable import AforesaidCore

@Suite struct LiveTests {
    private func words(_ text: String, _ start: Double, each: Double = 0.3) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { TimedWord(String($1), start + Double($0) * each, start + Double($0) * each + 0.25) }
    }
    private func stretch(_ text: String, _ start: Double) -> LiveTrack.Stretch {
        let w = words(text, start)
        return .init(end: w.last!.end + 0.2, words: w)
    }

    @Test func aSentenceIsFixedAfterAPauseAndNotBefore() {
        var t = LiveTrack("remote")
        let said = stretch("one two three", 2)  // ends at 3.05
        var r = t.read([said], until: 3.3, over: false)
        #expect(r.fixed.isEmpty && r.speaking?.words == said.words && t.from == 0)
        r = t.read([said], until: 3.5, over: false)
        #expect(r.speaking == nil && r.fixed.map(\.words) == [said.words] && abs(t.from - 3.05) < 1e-6)
        // The next one goes on exactly there.
        r = t.read([stretch("four", 3.6), stretch("five", 5)], until: 5.4, over: false)
        #expect(
            r.fixed.count == 1 && r.fixed[0].words.map(\.text) == ["four"] && abs(r.fixed[0].from - 3.05) < 1e-6
                && r.speaking?.words.map(\.text) == ["five"])
    }

    @Test func aPauseOrTheEndFixesEverything() {
        var t = LiveTrack("mic")
        let r = t.read([stretch("one two", 1)], until: 1.6, over: true)
        #expect(r.fixed.count == 1 && r.speaking == nil && t.from == 1.6)
    }

    @Test func silenceMovesOnAndTakesBackWhatWasNoSpeech() {
        var t = LiveTrack("remote")
        _ = t.read([stretch("hm", 1)], until: 1.5, over: false)
        let r = t.read([], until: 10, over: false)
        #expect(r.fixed == [.init(from: 0, end: 9, words: [])])  // clears what was shown under the same beginning
        #expect(t.from == 9 && t.until(100) == 29)  // an hour of silence is read in parts, never at once
    }

    @Test func longSpeechIsDividedAtItsLongestSilenceWithoutLosingWords() {
        var t = LiveTrack("mic")
        let all =
            words("a b c d e f g h i j k l m n o p q r", 0) + words("s t u v w x y z", 6.2)
            + words("1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20", 8.65)
        let r = t.read([.init(end: 14.9, words: all)], until: 15, over: false)
        #expect(r.fixed.count == 1 && r.fixed[0].words.last?.text == "r" && r.speaking?.words.first?.text == "s")
        #expect(r.fixed[0].words + r.speaking!.words == all)
        #expect(t.from > 5.35 && t.from < 6.2)
    }

    @Test func soundThatArrivesLateIsReadAfterAll() {
        var t = LiveTrack("remote")
        _ = t.read([], until: 9, over: false)
        #expect(t.from == 8)
        t.goBack(to: 9.5)  // a real silence: the new sound begins later
        #expect(t.from == 8)
        t.goBack(to: 2)
        #expect(t.from == 2)
    }

    /// The others' sound had come to 2 s, but silence was assumed up to 10 s. After an interruption, what arrives late must still be read.
    @Test func goesOnWhereTheSoundEndedAndNotWhereSilenceWasAssumed() throws {
        let line = try JSON.decoder.decode(
            Transcript.Line.self, from: Data(#"{"id":1,"track":"remote","speaker":null,"start":1,"end":1.5,"text":"x"}"#.utf8))
        var t = LiveText()
        t.add(LiveSegment(track: "remote", from: 0, end: 10, heard: 2, state: .done, lines: [line]))
        #expect(t.resume == ["remote": 2])
        t.add(LiveSegment(track: "remote", from: 2, end: 6, heard: 8, state: .done, lines: [line]))
        #expect(t.resume == ["remote": 6])  // heard further, but not read yet
        t.add(LiveSegment(track: "mic", from: 0, end: 3, state: .done, lines: [line]))  // written before this was noted
        #expect(t.resume["mic"] == 3)
    }

    @Test func aWindowWithoutAnyGapStillMovesOn() {
        var t = LiveTrack("mic")
        let r = t.read([.init(end: 20, words: [TimedWord("aaa", 0, 20)])], until: 20, over: false)
        #expect(r.fixed.count == 1 && t.from == 20)
    }

    @Test func aSegmentReplacesItselfAndKeepsItsPlace() throws {
        func segment(_ track: String, _ from: Double, _ text: String, _ state: LiveSegment.State) -> LiveSegment {
            LiveSegment(
                track: track, from: from, end: from + 2, state: state,
                lines: LineBuilder.live(
                    text.isEmpty ? [] : words(text, from + 0.5), track: track, turns: [SpeakerTurn(2, 0, 100)], remote: []))
        }
        var t = LiveText()
        t.add(segment("remote", 5, "later", .done))
        t.add(segment("mic", 1, "helo", .speaking))
        t.add(segment("mic", 1, "hello there.", .done))
        t.add(segment("mic", 8, "never fin", .speaking))
        #expect(t.segments.map { $0.lines[0].text } == ["hello there.", "later", "never fin"])
        #expect(t.segments[1].lines[0].speaker == "s3")  // the model's own number, so it survives an interruption
        #expect(Set(t.segments.flatMap { $0.lines.map(\.id) }).count == 3)
        t.add(segment("mic", 8, "", .done))
        #expect(t.segments.count == 2)
        t.add(segment("mic", 9, "x", .naming))
        t.dropUnfinished()
        t.add(segment("mic", 12, "y", .speaking))
        t.dropUnfinished()
        #expect(t.segments.map(\.state) == [.done, .done, .naming])  // fixed words stay, even without a speaker
        #expect(try JSON.decoder.decode(LiveText.self, from: JSON.line(t)) == t)
        var bad = t.segments[0]
        bad.lines[0].start = .infinity
        #expect(!bad.isSound)
    }

    @Test func aRunningRecordingCanBeReadInParts() throws {
        // Two files with a hole between them, and no end yet.
        let log = """
            {"type":"file","track":"mic","file":"mic-01.caf"}
            {"type":"anchor","file":"mic-01.caf","frame":0,"at":0}
            {"type":"file","track":"mic","file":"mic-02.caf"}
            {"type":"anchor","file":"mic-02.caf","frame":0,"at":14}
            """
        let t = Timeline(log: Data(log.utf8)) { $0 == "mic-01.caf" ? (480_000, 48000) : (24000, 24000) }
        #expect(!t.isFinished && t.end(of: "mic") == 15 && t.end(of: "remote") == 0)
        let part = try #require(t.part("mic", from: 8, to: 14.5))
        #expect(part.start == 8 && part.spans.map(\.frames) == [384_000..<480_000, 0..<12000])
        #expect(t.part("mic", from: 11, to: 13) == nil && t.part("remote", from: 0, to: 9) == nil)
    }
}
