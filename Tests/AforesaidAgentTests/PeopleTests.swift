import Foundation
import Testing

@testable import AforesaidAgent
@testable import AforesaidCore

@MainActor @Suite struct NamingTests {
    private func lines(_ speaker: String, _ from: Double, _ to: Double) -> [Transcript.Line] {
        [.init(id: Int(from) + 1, track: "remote", speaker: speaker, start: from, end: to, language: "en", text: "Hello.")]
    }
    /// A finished recording in which one of the others speaks for ten seconds.
    private func recording(_ d: Desk) async throws -> String {
        let id = try d.record()
        try d.engines.last!.succeed(lines: lines("s1", 0, 10))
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
        // The old ID still leads to the same person, and forgetting takes both.
        try d.controller.forget(person: tom.id)
        #expect(try d.store.peopleList().isEmpty && shown(d, first) == nil && shown(d, second) == nil)
        #expect(try d.store.namings(first).isEmpty && d.store.namings(second).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.store.root.path + "/people").isEmpty)
        for bad in ["../settings", "", tom.id] { #expect(throws: (any Error).self) { try d.controller.forget(person: bad) } }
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
