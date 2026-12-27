import Foundation
import Testing

@testable import AforesaidAgent
@testable import AforesaidCore

@MainActor @Suite struct NamingTests {
    private func lines(_ speaker: String, _ from: Double, _ to: Double) -> [Transcript.Line] {
        [.init(id: Int(from) + 1, track: "remote", speaker: speaker, start: from, end: to, language: "en", text: "Hello.")]
    }
    /// A finished recording in which one of the others speaks for ten seconds.
    private func recording(_ d: Desk, voices: [String: [Float]] = [:]) async throws -> String {
        let id = try d.record()
        try d.engines.last!.succeed(lines: lines("s1", 0, 10), voices: voices.mapValues { .init($0, 2, 8) })
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func shown(_ d: Desk, _ id: String) throws -> String? { try d.store.names(id, 1)["s1"] }
    private func copy(_ d: Desk, _ id: String) -> String {
        (try? String(contentsOf: d.store.folder(id).appendingPathComponent("transcript.md"), encoding: .utf8)) ?? ""
    }

    @Test func aNameFromTheCallIsInTheTranscript() async throws {
        let d = try Desk(live: true), id = try d.controller.start().id, engine = try #require(d.engines.last)
        engine.say(.init(live: .init(track: "remote", from: 0, end: 10, state: .done, lines: lines("s1", 0, 10))))
        try d.controller.name(id, .init(revision: nil, speaker: "s1", name: "Tom"))
        #expect(throws: (any Error).self) { try d.controller.name(id, .init(revision: nil, speaker: "s2", name: "Ann")) }
        #expect(throws: (any Error).self) { try d.controller.name(id, .init(revision: nil, speaker: "you", name: "Me")) }

        // The program starts again and counts from 1, but this can be somebody else.
        engine.end(1)
        d.pass(6)
        try #require(d.engines.last).say(.init(live: .init(track: "remote", from: 20, end: 30, state: .done, lines: lines("s1", 20, 30))))
        let live = d.controller.live.text(of: id)
        #expect(live.segments.flatMap(\.lines).map(\.speaker) == ["s1", "s2"])
        #expect(try d.store.names(id, nil, live: live) == ["s1": "Tom"])

        d.controller.stop(id)
        d.recorders.last!.finish()
        d.engines.last!.end(0)
        d.pass(2)
        try #require(d.engines.last).succeed(lines: lines("s2", 0, 10) + lines("s1", 20, 30))
        try await d.wait("published") { d.state(id) == .done }
        #expect(try d.store.speakers(id).transcript.mapValues(\.source) == ["s2": .carried])
        try await d.wait("copied") { copy(d, id).contains("**Tom**") && copy(d, id).contains("**Speaker 1**") }
        #expect(try d.store.transcript(id, 1).lines.map(\.speaker) == ["s2", "s1"])  // the transcript itself never changes
    }

    @Test func removingANameKeepsThePerson() async throws {
        let d = try Desk(), first = try await recording(d), second = try await recording(d)
        try d.controller.name(first, .init(revision: 1, speaker: "s1", name: " Tom "))
        try d.controller.name(second, .init(revision: 1, speaker: "s1", name: "tom"))  // the same name is the same person
        let tom = try #require(d.store.peopleList().first)
        #expect(try d.store.peopleList().count == 1 && tom.recordings.map(\.id) == [second, first])

        try d.controller.rename(person: tom.id, "")
        #expect(try shown(d, first) == nil && shown(d, second) == nil)
        try await d.wait("copies without the name") { !copy(d, first).lowercased().contains("tom") && copy(d, first).contains("Speaker 1") }
        // Naming the speaker again in one recording brings the same person back in all.
        try d.controller.name(second, .init(revision: 1, speaker: "s1", name: "Thomas"))
        #expect(try shown(d, first) == "Thomas" && d.store.peopleList().map(\.id) == [tom.id])
        try await d.wait("copies with the new name") { copy(d, first).contains("**Thomas**") && copy(d, second).contains("**Thomas**") }

        // "This is not Thomas" is only about this recording.
        try d.controller.name(second, .init(revision: 1, speaker: "s1", not: tom.id))
        #expect(try shown(d, first) == "Thomas" && shown(d, second) == nil)
    }

    @Test func mergedPeopleAreOneAndForgottenOnesAreGone() async throws {
        let d = try Desk(), first = try await recording(d), second = try await recording(d)
        try d.controller.name(first, .init(revision: 1, speaker: "s1", name: "Tom"))
        try d.controller.name(second, .init(revision: 1, speaker: "s1", name: "Thomas"))
        let all = try d.store.peopleList(), tom = all.first { $0.name == "Tom" }!, thomas = all.first { $0.name == "Thomas" }!
        try d.controller.merge(person: tom.id, into: thomas.id)
        #expect(try shown(d, first) == "Thomas" && d.store.peopleList().map(\.recordings.count) == [2])
        #expect(throws: (any Error).self) { try d.controller.merge(person: thomas.id, into: tom.id) }
        // Whoever still sees Tom has not seen that this is Thomas now.
        for stale in [{ try d.controller.forget(person: tom.id) }, { try d.controller.rename(person: tom.id, "Tim") }] {
            #expect(throws: (any Error).self) { try stale() }
        }
        #expect(try shown(d, first) == "Thomas" && shown(d, second) == "Thomas")
        try d.controller.forget(person: thomas.id)
        #expect(try d.store.peopleList().isEmpty && shown(d, first) == nil && shown(d, second) == nil)
        #expect(try d.store.namings(first).isEmpty && d.store.namings(second).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.store.root.path + "/people").isEmpty)
        for bad in ["../settings", "", tom.id] { #expect(throws: (any Error).self) { try d.controller.forget(person: bad) } }
    }

    @Test func aVoiceOnlyAsksAndIsForgottenWithThePerson() async throws {
        let d = try Desk(), first = try await recording(d, voices: ["s1": [1, 0, 0]]),
            second = try await recording(d, voices: ["s1": [0.9, 0.1, 0]])
        func asked(_ id: String) throws -> SpeakerIdentity? { try d.store.speakers(id).transcript["s1"] }
        #expect(try asked(second) == nil)
        try d.controller.name(first, .init(revision: 1, speaker: "s1", name: "Tom"))
        let tom = try #require(d.store.peopleList(samples: true).first)
        #expect(tom.sample == .init(recording: first, start: 0, end: 10))
        #expect(try asked(second) == .init(person: tom.id, name: "Tom", source: .suggested))
        #expect(try d.store.names(second, 1).isEmpty && !copy(d, second).contains("Tom"))  // nothing says it as a fact

        // A suggestion is not a reason for the next one, and "no" ends it.
        let third = try await recording(d, voices: ["s1": [0.55, 0.83, 0]])
        #expect(try asked(third)?.name == "Tom" && d.store.knownVoices()[tom.id]?.count == 1)
        try d.controller.name(third, .init(revision: 1, speaker: "s1", not: tom.id))
        #expect(try asked(third) == nil)
        try d.controller.rename(person: tom.id, "")
        #expect(try asked(second) == nil)  // nobody to ask for by name

        try d.controller.forget(person: tom.id)
        #expect(d.store.voices(first, 1)?.voices.isEmpty == true && d.store.voices(second, 1)?.voices.count == 1)
        // A new transcript that finds two people in the same speech does not bring the voice back. Others are kept.
        try d.controller.jobs.add(first)
        try #require(d.engines.last).succeed(
            lines: lines("s1", 0, 4) + lines("s2", 5, 10) + lines("s3", 20, 30),
            voices: ["s1": .init([1, 0, 0], 0, 4), "s2": .init([1, 0, 0], 5, 10), "s3": .init([0, 1, 0], 20, 30)])
        try await d.wait("published again") { (try? d.store.find(first).transcript?.revision) == 2 && d.state(first) == .done }
        #expect(d.store.voices(first, 2)?.voices.keys.sorted() == ["s3"])
    }

    @Test func aSampleIsTheLongestSentenceOfOnePersonAlone() async throws {
        let d = try Desk(), id = try d.record()
        var you = lines("you", 24, 26)[0]
        you.track = "mic"
        // The longest one is not theirs alone.
        try d.engines.last!.succeed(
            lines: lines("s1", 0, 3) + lines("s1", 5, 9) + lines("s1", 20, 28) + [you] + lines("s2", 40, 55) + lines("s3", 60, 60.5))
        try await d.wait("published") { d.state(id) == .done }
        for (speaker, name) in [("s1", "Tom"), ("s2", "Ann"), ("s3", "Bob")] {
            try d.controller.name(id, .init(revision: 1, speaker: speaker, name: name))
        }
        let samples = try d.store.peopleList(samples: true).map(\.sample)
        #expect(samples == [.init(recording: id, start: 40, end: 50), nil, .init(recording: id, start: 5, end: 9)])  // Ann, Bob, Tom
    }

    /// The name is given during a call, and nothing of the text is on the disk yet.
    @Test func forgettingDuringACallCountsForTheTranscript() async throws {
        let d = try Desk(live: true), id = try d.controller.start().id
        d.engines.last!.say(.init(live: .init(track: "remote", from: 0, end: 10, state: .done, lines: lines("s1", 0, 10))))
        try FileManager.default.removeItem(at: d.store.liveFile(id))
        try d.controller.name(id, .init(revision: nil, speaker: "s1", name: "Tom"))
        try d.controller.forget(person: d.store.peopleList()[0].id)
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.engines.last!.end(0)
        d.pass(2)
        try #require(d.engines.last).succeed(lines: lines("s1", 0, 10), voices: ["s1": .init([1, 0, 0], 2, 8)])
        try await d.wait("published") { d.state(id) == .done }
        #expect(d.store.voices(id, 1)?.voices.isEmpty == true)
    }

    /// Also a short piece, and one in which somebody else spoke too.
    @Test(arguments: [0.7, 10]) func littleOfAForgottenVoiceIsTooMuch(_ seconds: Double) async throws {
        let d = try Desk(), id = try d.record()
        var theirs = lines("s1", 0, seconds)
        if seconds > 1 { theirs[0].flags = [.overlap] }
        try d.engines.last!.succeed(lines: theirs)
        try await d.wait("published") { d.state(id) == .done }
        try d.controller.name(id, .init(revision: 1, speaker: "s1", name: "Tom"))
        try d.controller.forget(person: d.store.peopleList()[0].id)
        try d.controller.jobs.add(id)
        try #require(d.engines.last).succeed(
            lines: lines("s1", 0, 10) + lines("s2", 20, 30),
            voices: ["s1": .init([1, 0, 0], 0, 10), "s2": .init([0, 1, 0], 20, 30)])
        try await d.wait("published again") { (try? d.store.find(id).transcript?.revision) == 2 && d.state(id) == .done }
        #expect(d.store.voices(id, 2)?.voices.keys.sorted() == ["s2"])
    }

    @Test func peopleGoToAnotherMac() async throws {
        let here = try Desk(), there = try Desk()
        let first = try await recording(here, voices: ["s1": [1, 0, 0]])
        try here.controller.name(first, .init(revision: 1, speaker: "s1", name: "Tom"))
        let file = try here.store.exportPeople(), tom = try #require(file.people.first)
        #expect(file.people.count == 1 && tom.voices == [.init(model: "test", vector: [1, 0, 0])])

        let theirs = try await recording(there, voices: ["s1": [0.9, 0.1, 0]])
        #expect(try there.controller.importPeople(file) == .init(added: 1, known: 0))
        #expect(try there.controller.importPeople(file) == .init(added: 0, known: 1))
        func asked() throws -> SpeakerIdentity? { try there.store.speakers(theirs).transcript["s1"] }
        #expect(try asked() == .init(person: tom.id, name: "Tom", source: .suggested))
        #expect(try there.store.exportPeople() == file)  // what came in goes out again
        // Forgotten means everything, also what came from the other Mac.
        try there.controller.forget(person: tom.id)
        #expect(try asked() == nil && there.store.people().isEmpty)
    }

    @Test func theSameNameIsTheSamePerson() async throws {
        let d = try Desk(), id = try await recording(d, voices: ["s1": [0, 1, 0]])
        try d.controller.name(id, .init(revision: 1, speaker: "s1", name: "Tom"))
        let mine = try #require(d.store.peopleList().first), other = UUID().uuidString
        let voice = Person.Voice(model: "test", vector: [0, 0.9, 0.1])
        #expect(try d.controller.importPeople(.init(people: [.init(id: other, name: "tom", voices: [voice])])) == .init(added: 0, known: 1))
        #expect(try d.store.peopleList().map(\.id) == [mine.id] && d.store.people()[mine.id]?.voices == [voice])
        #expect(try shown(d, id) == "Tom")
        // Renamed there, still the same person here.
        #expect(try d.controller.importPeople(.init(people: [.init(id: other, name: "Tomas", voices: [])])).known == 1)
        #expect(try d.store.peopleList().map(\.name) == ["Tom"])

        // Twice in one file, under two IDs.
        let twice = [voice, .init(model: "test", vector: [0, 0.8, 0.2])].map {
            PeopleFile.Entry(id: UUID().uuidString, name: "Bob", voices: [$0])
        }
        #expect(try d.controller.importPeople(.init(people: twice)) == .init(added: 1, known: 1))
        #expect(d.store.people().values.first { $0.name == "Bob" }?.voices?.count == 2)

        // A voice that cannot be compared does not get in the way of the others.
        try d.controller.forget(person: d.store.people().values.first { $0.name == "Bob" }!.id)
        let mixed = [[Float](arrayLiteral: 1, 0), [1, 0, 0]].map { Person.Voice(model: "test", vector: $0) }
        let eve = PeopleFile.Entry(id: UUID().uuidString, name: "Eve", voices: mixed)
        _ = try d.controller.importPeople(.init(people: [eve]))
        let next = try await recording(d, voices: ["s1": [1, 0, 0]])
        #expect(try d.store.speakers(next).transcript["s1"]?.name == "Eve")

        // Forgetting was interrupted after the person, before the links. The ID comes back, first as another name for somebody here.
        let naming = d.store.folder(next).appendingPathComponent("people.json")
        try d.controller.name(next, .init(revision: 1, speaker: "s1", person: d.store.people().values.first { $0.name == "Eve" }!.id))
        let links = try Data(contentsOf: naming)
        try d.controller.forget(person: eve.id.lowercased())
        try links.write(to: naming)
        _ = try d.controller.importPeople(.init(people: [.init(id: UUID().uuidString, name: "Eve", voices: []), eve]))
        #expect(try d.store.names(next, 1).isEmpty)

        // A merge keeps the voices.
        _ = try d.controller.importPeople(.init(people: [.init(id: UUID().uuidString, name: "Ann", voices: [])]))
        let ann = try #require(d.store.peopleList().first { $0.name == "Ann" })
        try d.controller.merge(person: mine.id, into: ann.id)
        #expect(d.store.people()[ann.id]?.voices == [voice])

        // One bad entry, and nothing is saved.
        let before = d.store.people(), good = PeopleFile.Entry(id: UUID().uuidString, name: "Zoe", voices: [])
        for bad in [
            PeopleFile.Entry(id: "../settings", name: "X", voices: []), .init(id: other, name: " ", voices: []),
            .init(id: other, name: "X", voices: [.init(model: "test", vector: [0, 0])])
        ] { #expect(throws: (any Error).self) { try d.controller.importPeople(.init(people: [good, bad])) } }
        #expect(d.store.people() == before)
    }

    @Test func voicesThatCannotBeReadAreForgottenToo() async throws {
        let d = try Desk(), id = try await recording(d, voices: ["s1": [1, 0, 0]])
        try d.controller.name(id, .init(revision: 1, speaker: "s1", name: "Tom"))
        let file = d.store.folder(id).appendingPathComponent("voices/1.json")
        try (Data(contentsOf: file) + Data("x".utf8)).write(to: file)
        try d.controller.forget(person: d.store.peopleList()[0].id)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aChainOfMergedPeopleIsForgotten() async throws {
        let d = try Desk()
        for name in ["A", "B", "C"] { try d.controller.name(try await recording(d), .init(revision: 1, speaker: "s1", name: name)) }
        let ids = try d.store.peopleList().map(\.id)
        try d.controller.merge(person: ids[0], into: ids[1])
        try d.controller.merge(person: ids[1], into: ids[2])
        try d.controller.forget(person: ids[2])
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.store.root.path + "/people").isEmpty)
    }

    @Test(arguments: ["crash", "call"]) func aFinishedTextSurvivesTheExtras(_ what: String) async throws {
        let d = try Desk(), id = try d.record(), engine = try #require(d.engines.last)
        try engine.write(lines: lines("s1", 0, 10))
        engine.say(.init(written: true))
        if what == "call" {
            _ = try d.controller.start()
            #expect(engine.stopped)
        }
        engine.end(what == "call" ? 3 : 6)
        try await d.wait("published") { d.state(id) == .done }
        #expect(try d.store.transcript(id, 1).lines.count == 1 && d.engines.count == 1)
    }

    @Test func aCorrectionOutlivesThePersonItNamed() async throws {
        let d = try Desk(live: true), id = try d.controller.start().id
        d.engines.last!.say(.init(live: .init(track: "remote", from: 0, end: 10, state: .done, lines: lines("s1", 0, 10))))
        try d.controller.name(id, .init(revision: nil, speaker: "s1", name: "Tom"))
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.engines.last!.end(0)
        d.pass(2)
        try #require(d.engines.last).succeed(lines: lines("s1", 0, 10))
        try await d.wait("published") { d.state(id) == .done }
        try d.controller.name(id, .init(revision: 1, speaker: "s1", name: "Ann"))
        try d.controller.forget(person: d.store.peopleList().first { $0.name == "Ann" }!.id)
        #expect(try shown(d, id) == nil)
    }

    @Test func aForgottenNameIsNotLeftInACopy() async throws {
        let d = try Desk(), id = try await recording(d)
        try d.controller.name(id, .init(revision: 1, speaker: "s1", name: "Tom"))
        try await d.wait("copied") { copy(d, id).contains("**Tom**") }
        try d.store.forget(d.store.peopleList()[0].id)  // and the app stops before it writes the copy again
        #expect(try d.store.hasOldCopy(d.store.find(id)))
        try d.restart()
        try await d.wait("copied again") { copy(d, id).contains("**Speaker 1**") }
        #expect(try !d.store.hasOldCopy(d.store.find(id)))
    }

    @Test func twoPeopleCannotGetOneName() async throws {
        let d = try Desk(), first = try await recording(d), second = try await recording(d)
        try d.controller.name(first, .init(revision: 1, speaker: "s1", name: "Tom"))
        try d.controller.name(second, .init(revision: 1, speaker: "s1", name: "Ann"))
        let tom = try d.store.peopleList().first { $0.name == "Tom" }!
        #expect(throws: (any Error).self) { try d.controller.rename(person: tom.id, "ann") }
        try d.controller.rename(person: tom.id, "TOM")
    }

    @Test func aDamagedFileIsNotWrittenOver() async throws {
        let d = try Desk(), id = try await recording(d), file = d.store.folder(id).appendingPathComponent("people.json")
        try Data("damaged".utf8).write(to: file)
        #expect(throws: (any Error).self) { try d.controller.name(id, .init(revision: 1, speaker: "s1", name: "Tom")) }
        #expect(try Data(contentsOf: file) == Data("damaged".utf8))
    }

    @Test func badNamesAreRefused() async throws {
        let d = try Desk(), id = try await recording(d)
        for name in ["", "  ", "a\nb", String(repeating: "x", count: 101)] {
            #expect(throws: (any Error).self) { try d.controller.name(id, .init(revision: 1, speaker: "s1", name: name)) }
        }
        #expect(throws: (any Error).self) { try d.controller.name(id, .init(revision: 1, speaker: "s1")) }
        #expect(try d.store.peopleList().isEmpty)
    }
}
