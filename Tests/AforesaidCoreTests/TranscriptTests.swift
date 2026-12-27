import Foundation
import Testing

@testable import AforesaidCore

private func log(_ lines: String...) -> Data { Data((lines.joined(separator: "\n") + "\n").utf8) }
private func file(_ name: String, _ track: String = "mic") -> String { #"{"type":"file","track":"\#(track)","file":"\#(name)"}"# }
private func anchor(_ name: String, _ frame: Int, _ at: Double) -> String {
    #"{"type":"anchor","file":"\#(name)","frame":\#(frame),"at":\#(at)}"#
}
private func end(_ at: Double) -> String { #"{"type":"end","at":\#(at)}"# }

@Suite struct TimelineTests {
    @Test func filesWithDifferentRatesLandAtTheirTime() {
        let t = Timeline(log: log(file("a"), anchor("a", 0, 2), file("b"), anchor("b", 0, 3.25), end(5))) {
            $0 == "a" ? (48000, 48000) : (44100, 44100)
        }
        #expect(t.problems.isEmpty)
        #expect(t.spans.map(\.start) == [2, 3.25] && t.spans.map(\.end) == [3, 4.25])
        #expect(t.locate("mic", at: 3.75)! == ("b", 22050))
        #expect(t.locate("mic", at: 3.1) == nil && t.locate("mic", at: 1) == nil && t.locate("remote", at: 3.75) == nil)
        let pieces = Piece.split(t.stretches("mic"))
        #expect(pieces.count == 1 && pieces[0].position(3.25) == 20000)
    }
    @Test func driftIsSpreadAndHolesStay() {
        // 48000 frames take 1.001 s, then 0.5 s are missing.
        let t = Timeline(log: log(file("a"), anchor("a", 0, 0), anchor("a", 48000, 1.001), anchor("a", 96000, 2.501), end(9))) { _ in
            (144000, 48000)
        }
        #expect(t.spans.map(\.end) == [1.001, 2.001, 3.501])
        #expect(t.stretches("mic").count == 2)
        #expect(t.stretches("mic")[0].frames == 0..<96000)
    }
    @Test func anHourOfDriftNeverAddsUp() {
        var lines = [file("a")]
        for i in 0..<360 { lines.append(anchor("a", i * 480000, Double(i) * 10.0005)) }  // 50 parts per million
        let t = Timeline(log: Data((lines + [end(3600.18)]).joined(separator: "\n").utf8)) { _ in (360 * 480000, 48000) }
        let s = t.stretches("mic")
        #expect(s.count > 5 && s.count < 40)
        for x in s { #expect(abs(Double(x.frames.count) / x.rate - (x.end - x.start)) < 0.011) }
        #expect(s.last!.frames.upperBound == 360 * 480000)
    }
    @Test func aClockThatJumpsBackKeepsTheFirstAudio() {
        let t = Timeline(log: log(file("a"), anchor("a", 0, 0), anchor("a", 1000, 0.5), end(9))) { _ in (2000, 1000) }
        #expect(t.spans.map(\.start) == [0, 1] && t.spans[1].frames == 1500..<2000)
    }
    @Test func soundAfterTheEndIsLeftOut() {
        let t = Timeline(log: log(file("a"), anchor("a", 0, 0), end(1.5))) { _ in (2000, 1000) }
        #expect(t.spans[0].frames == 0..<1500)
    }
    @Test func damageIsReportedAndTheRestIsUsed() {
        let t = Timeline(log: log(file("a"), anchor("a", 0, 0), file("b"), anchor("b", 0, 5), file("c"), "{\"type\":\"anch")) {
            $0 == "b" ? nil : (1000, 1000)
        }
        #expect(t.spans.count == 1 && t.end == 1)
        #expect(t.problems.count == 4)  // broken line, unreadable b, unplaced c, no end
    }
    @Test func missingSoundIsReportedButPausesAreNot() {
        let t = Timeline(
            log: log(
                file("a"), anchor("a", 0, 0), #"{"type":"paused","at":1}"#, #"{"type":"resumed","at":30}"#, file("b"), anchor("b", 0, 30.1),
                file("c"), anchor("c", 0, 40), end(41))
        ) { _ in (1000, 1000) }
        #expect(t.missing("mic") == [31.1...40])
        #expect(t.missing("remote") == [30...41])  // the pause itself is not missing sound
    }
    @Test func aLongPauseStartsANewPiece() {
        let t = Timeline(log: log(file("a"), anchor("a", 0, 0), file("b"), anchor("b", 0, 600), end(601))) { _ in (1000, 1000) }
        #expect(Piece.split(t.stretches("mic")).map(\.start) == [0, 600])
    }
}

@Suite struct LineTests {
    func words(_ text: String, from: Double, each: Double = 0.4) -> [TimedWord] {
        text.split(separator: " ").enumerated().map {
            TimedWord(String($1), from + Double($0) * each, from + Double($0) * each + each * 0.8)
        }
    }
    @Test func sentencesAndSpeakersMakeLines() {
        let l = LineBuilder.lines(
            mic: words("Да, конечно.", from: 3), remote: words("Hello there. How are you?", from: 0) + words("Fine.", from: 5),
            turns: [.init(4, 0, 2.1), .init(1, 4.9, 6)])
        #expect(l.map(\.text) == ["Hello there.", "How are you?", "Да, конечно.", "Fine."])
        #expect(l.map(\.speaker) == ["s1", "s1", "you", "s2"])
        #expect(l.map(\.language) == ["en", "en", "ru", "en"])
        #expect(l.map(\.id) == [1, 2, 3, 4])
    }
    @Test func talkingAtOnceStaysWithTheSpeakerAndIsMarked() {
        let l = LineBuilder.lines(mic: [], remote: words("one two three four", from: 0), turns: [.init(1, 0, 2), .init(2, 0.4, 2)])
        #expect(l.count == 1 && l[0].speaker == "s1" && l[0].flags == [.overlap])
    }
    @Test func oneDoubtfulWordMarksTheLine() {
        let l = LineBuilder.lines(mic: [], remote: words("one two three four", from: 0), turns: [.init(1, 0, 2), .init(2, 1.2, 1.55)])
        #expect(l.count == 1 && l[0].flags == [.overlap])
    }
    @Test func aSpeakerFromLongAgoDoesNotWin() {
        let l = LineBuilder.lines(
            mic: [], remote: [TimedWord("Yes.", 0, 0.3), TimedWord("no", 9.9, 10.2)],
            turns: [.init(1, 0, 0.5), .init(2, 9.7, 11), .init(1, 10, 11)])
        #expect(l.map(\.speaker) == ["s1", "s2"])
    }
    @Test func aWordJustOutsideATurnBelongsToIt() {
        let l = LineBuilder.lines(
            mic: [], remote: [TimedWord("Yep.", 2.3, 2.5), TimedWord("Hm.", 5, 5.2)], turns: [.init(1, 0, 2), .init(2, 8, 9)])
        #expect(l.map(\.speaker) == ["s1", nil])
        #expect(
            LineBuilder.live([TimedWord("Yep.", 2.3, 2.5)], track: "remote", turns: [.init(1, 0, 2)], remote: []).map(\.speaker) == [nil])
    }
    @Test func wordsWithoutASpeakerAreKept() {
        let l = LineBuilder.lines(mic: [], remote: words("lost words", from: 10), turns: [.init(1, 0, 2), .init(2, 3, 4)])
        #expect(l.count == 1 && l[0].speaker == nil && l[0].text == "lost words")
        #expect(LineBuilder.lines(mic: [], remote: words("lost words", from: 10), turns: []).map(\.speaker) == [nil])
    }
    @Test func theOnlyOtherPersonSaidEverything() {
        let l = LineBuilder.lines(mic: [], remote: words("Hello.", from: 0) + words("Bye.", from: 60), turns: [.init(3, 0, 2)])
        #expect(l.map(\.speaker) == ["s1", "s1"])
        #expect(l.map(\.flags) == [nil, [.far]])
        #expect(WhoIsWho.alone(l).count == 1)  // the other line helps to find no name
    }
    @Test func echoIsMarkedButNeverRemoved() {
        let said = "we should ship this on friday"
        let l = LineBuilder.lines(
            mic: words(said, from: 0.2) + words("yes", from: 6), remote: words(said, from: 0) + words("yes", from: 5.9),
            turns: [.init(1, 0, 9)])
        #expect(l.filter { $0.track == "mic" }.map(\.flags) == [[.echo], nil])
        let mine = LineBuilder.lines(
            mic: words("no we will do that on monday", from: 0.2), remote: words(said, from: 0), turns: [.init(1, 0, 9)])
        #expect(mine.first { $0.track == "mic" }!.flags == nil)
    }
    @Test func languageComesFromTheAlphabet() {
        #expect(LineBuilder.language("Привет") == "ru" && LineBuilder.language("Hi") == "en" && LineBuilder.language("12:30") == nil)
        #expect(LineBuilder.language("Давай сделаем deploy завтра утром") == "mixed")
    }
    @Test func unsoundResultsAreRefused() {
        var t = Transcript(
            recording: "m", revision: 1, job: "j", models: "x", createdAt: Date(), duration: 5, partial: false, warnings: [],
            lines: LineBuilder.lines(mic: words("Hello there.", from: 0), remote: [], turns: []))
        #expect(t.isSound)
        t.lines[0].end = 50
        #expect(!t.isSound)
    }
}
