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
