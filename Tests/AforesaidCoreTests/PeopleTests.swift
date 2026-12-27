import Foundation
import Testing

@testable import AforesaidCore

@Suite struct PeopleTests {
    private let tom = Person(name: "Tom", at: .distantPast), ann = Person(name: "Ann", at: .distantPast)
    private var people: [String: Person] { [tom.id: tom, ann.id: ann] }

    private func line(_ speaker: String?, _ start: Double, _ end: Double, _ flags: [Transcript.Line.Flag]? = nil) -> Transcript.Line {
        .init(id: Int(start * 10), track: "remote", speaker: speaker, start: start, end: end, language: nil, text: "x", flags: flags)
    }
    private func named(_ revision: Int?, _ speaker: String, _ p: Person, wrong: Bool? = nil, at: Double = 0) -> Naming {
        .init(revision: revision, speaker: speaker, person: p.id, isWrong: wrong, at: Date(timeIntervalSince1970: at))
    }
    private func who(_ revision: Int?, _ texts: [Int?: [Transcript.Line]], _ namings: [Naming]) -> [String: String] {
        WhoIsWho.identities(revision, texts, namings, people).mapValues { "\($0.name ?? "-") \($0.source.rawValue)" }
    }

    @Test func aNameFollowsTheVoiceAndNotTheNumber() {
        // Tom is speaker 1 in the live text and speaker 2 in the transcript.
        let texts: [Int?: [Transcript.Line]] = [
            nil: [line("s1", 10, 14), line("s2", 15, 20), line("s1", 21, 25)],
            1: [line("s2", 9.8, 14.1), line("s1", 15, 20), line("s2", 21, 24.9)]
        ]
        #expect(who(1, texts, [named(nil, "s1", tom)]) == ["s2": "Tom carried"])
        #expect(who(nil, texts, [named(nil, "s1", tom)]) == ["s1": "Tom confirmed"])
        #expect(who(nil, texts, [named(1, "s1", ann)]) == ["s2": "Ann carried"])
    }

    @Test func anUnclearMatchIsOnlyAQuestion() {
        let live = [line("s1", 0, 20)]
        // The transcript found two people where the live text had one, and the other way round.
        #expect(
            who(1, [nil: live, 1: [line("s1", 0, 12), line("s2", 12, 20)]], [named(nil, "s1", tom)]) == [
                "s1": "Tom suggested", "s2": "Tom suggested"
            ])
        #expect(who(1, [nil: [line("s1", 0, 12), line("s2", 12, 20)], 1: live], [named(nil, "s1", tom)]) == ["s1": "Tom suggested"])
        // Too short, somebody else, or all of it with others talking.
        #expect(who(1, [nil: [line("s1", 0, 3)], 1: [line("s1", 0, 3)]], [named(nil, "s1", tom)]) == ["s1": "Tom suggested"])
        #expect(who(1, [nil: live, 1: [line("s1", 30, 50)]], [named(nil, "s1", tom)]) == [:])
        #expect(who(1, [nil: live, 1: [line("s1", 0, 20, [.overlap])]], [named(nil, "s1", tom)]) == [:])
    }

    @Test func aFewSecondsNeverNameALongTalker() {
        #expect(who(1, [nil: [line("s1", 0, 5)], 1: [line("s2", 0, 55)]], [named(nil, "s1", tom)]) == ["s2": "Tom suggested"])
        #expect(who(1, [nil: [line("s1", 0, 55)], 1: [line("s2", 0, 5)]], [named(nil, "s1", tom)]) == ["s2": "Tom suggested"])
        // The same three seconds twice are still three seconds.
        #expect(
            who(1, [nil: [line("s1", 0, 3), line("s1", 0, 3)], 1: [line("s1", 0, 3)]], [named(nil, "s1", tom)]) == ["s1": "Tom suggested"])
        // The live text began late, but knows most of it.
        #expect(who(1, [nil: [line("s1", 20, 55)], 1: [line("s2", 0, 55)]], [named(nil, "s1", tom)]) == ["s2": "Tom carried"])
        // Two people whom the user told apart are one speaker here.
        let two: [Int?: [Transcript.Line]] = [nil: [line("s1", 0, 50), line("s2", 50, 55)], 1: [line("s1", 0, 55)]]
        #expect(who(1, two, [named(nil, "s2", ann), named(nil, "s1", tom)]) == ["s1": "Tom suggested"])
        #expect(who(1, two, [named(nil, "s2", tom), named(nil, "s1", tom)]) == ["s1": "Tom carried"])
        // The same when the other one was named in another text.
        let three: [Int?: [Transcript.Line]] = [nil: [line("s1", 0, 50)], 1: [line("s2", 50, 55)], 2: [line("s1", 0, 55)]]
        #expect(who(2, three, [named(1, "s2", ann), named(nil, "s1", tom)]) == ["s1": "Tom suggested"])
    }

    @Test func aNoCountsForEveryPartAndUntilAYes() {
        let texts: [Int?: [Transcript.Line]] = [
            nil: [line("s1", 0, 12)], 1: [line("s1", 0, 30)], 2: [line("s1", 0, 12), line("s2", 12, 30)]
        ]
        #expect(who(2, texts, [named(nil, "s1", tom), named(1, "s1", tom, wrong: true)]) == [:])
        let same: [Int?: [Transcript.Line]] = [nil: [line("s1", 0, 12)], 1: [line("s1", 0, 12)], 2: [line("s1", 0, 12)]]
        #expect(who(2, same, [named(nil, "s1", tom, wrong: true), named(1, "s1", tom)]) == ["s1": "Tom carried"])
        // The clock was set back between the two.
        #expect(who(2, same, [named(nil, "s1", tom, at: 9), named(1, "s1", ann, at: 2)]) == ["s1": "Ann carried"])
    }

    @Test func aVoiceNeedsToBeCloseAndClearlyTheClosest() {
        let known: [String: [[Float]]] = ["tom": [[2, 0, 0], [1, 0.2, 0]], "ann": [[0, 1, 0]]]
        #expect(VoiceMatch.best([1, 0.1, 0], among: known, not: []) == "tom")
        #expect(VoiceMatch.best([1, 1.1, 0], among: known, not: []) == nil)
        #expect(VoiceMatch.best([0, 0, 1], among: known, not: []) == nil)
        #expect(VoiceMatch.best([1, 1, 0], among: known, not: ["ann"]) == "tom")
        #expect(VoiceMatch.best([1, 0, 0], among: [:], not: []) == nil)
    }

    @Test func aVoiceIsTakenWhereNobodyElseSpeaks() {
        let turns = [SpeakerTurn(0, 0, 4), SpeakerTurn(1, 3, 5), SpeakerTurn(0, 6, 12), SpeakerTurn(0, 14, 14.5), SpeakerTurn(1, 20, 23)]
        let found = VoiceSpans.choose(turns, there: [0...8, 9...30])
        #expect(found == [0: [0...3, 9...12, 6...8]] || found == [0: [9...12, 0...3, 6...8]])  // speaker 1 was hardly alone
        #expect(VoiceSpans.choose([SpeakerTurn(0, 0, 60)], there: [0...60]) == [0: [0...10]])
        #expect(VoiceSpans.choose([SpeakerTurn(0, 0, 9.9), SpeakerTurn(0, 20, 22)], there: [0...60]) == [0: [0...9.9]])
    }

    @Test func theUsersNewestWordCounts() {
        let same = [line("s1", 0, 20)], texts: [Int?: [Transcript.Line]] = [nil: same, 1: same, 2: same]
        // The live name was corrected in the first transcript. The second one follows the correction.
        #expect(who(2, texts, [named(nil, "s1", tom, at: 1), named(1, "s1", ann, at: 2)]) == ["s1": "Ann carried"])
        #expect(who(1, texts, [named(nil, "s1", tom, at: 1), named(1, "s1", tom, wrong: true, at: 2)]) == [:])
        #expect(who(2, texts, [named(nil, "s1", tom, at: 1), named(1, "s1", tom, wrong: true, at: 2)]) == [:])
        #expect(who(1, texts, [named(nil, "s1", tom, at: 3), named(1, "s1", ann, at: 2)]) == ["s1": "Ann confirmed"])
        #expect(who(1, texts, [.init(revision: 1, speaker: "s1", person: "nobody", at: .now)]) == [:])
    }

    @Test func speakersOfALaterRunGetNewNumbers() {
        var text = LiveText()
        text.add(.init(track: "remote", from: 0, end: 5, state: .done, lines: [line("s1", 0, 2), line("s2", 3, 5)]))
        var next = LiveSegment(track: "remote", from: 6, end: 9, state: .done, lines: [line("s1", 6, 8), line(nil, 8, 9)])
        next.moveSpeakers(by: text.speakers)
        #expect(next.lines.map(\.speaker) == ["s3", nil])
        var mine = LiveSegment(track: "mic", from: 6, end: 9, state: .done, lines: [line("you", 6, 8)])
        mine.moveSpeakers(by: 2)
        #expect(mine.lines[0].speaker == "you")
    }
}
