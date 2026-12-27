import Foundation
import Testing

@testable import AforesaidAgent
@testable import AforesaidCore

@MainActor @Suite struct SearchTests {
    private func recording(_ d: Desk, _ texts: String..., speaker: String = "s1") async throws -> String {
        let id = try d.record()
        try d.engines.last!.succeed(
            lines: texts.enumerated().map {
                .init(
                    id: $0 + 1, track: "remote", speaker: speaker, start: Double($0 * 10), end: Double($0 * 10 + 8), language: nil, text: $1
                )
            })
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func texts(_ d: Desk, _ query: String, person: String? = nil, recording: String? = nil) async throws -> [String] {
        try await d.controller.search.find(.init(text: query, person: person, recording: recording)).hits.map(\.text)
    }

    @Test func findsOtherFormsPartsAndPhrases() async throws {
        let d = try Desk()
        let meeting = "Перенесём встречу на пятницу.", deploy = "Они задеплоили всё вчера.", budget = "We decided to cut the budget."
        let other = "Cut it out, the meetings are about the budget."
        _ = try await recording(d, meeting, deploy, budget, other)
        let expected: [(String, [String])] = [
            ("встреча", [meeting]), ("ПЯТНИЦА встреча", [meeting]),
            ("деплой", [deploy]), ("все", [deploy]),  // a word macOS does not know, and е for ё
            ("decide", [budget]), ("meeting", [other]),
            ("cut budget", [budget, other]), ("the budget cut", [budget, other]), ("about the budget", [other]), ("it out", [other]),
            ("budget friday", []), ("пятницу5", []), (" ?! ", []), (#"" OR NEAR(* 'x"#, [])
        ]
        var words = Words()  // macOS makes the forms, and each version knows other words
        for (query, found) in expected {
            #expect(
                try await texts(d, query) == found,
                "\(query) as \(words.forms(query)) in \((found + [meeting, deploy, budget, other]).map { words.forms($0) })")
        }
    }

    @Test(.enabled("macOS has not fetched Russian here") { Words.hasRussian }) func findsRussianForms() async throws {
        let d = try Desk(), meeting = "Перенесём встречу на пятницу."
        _ = try await recording(d, meeting)
        #expect(try await texts(d, "ВСТРЕЧАМИ пятница") == [meeting])
    }

    @Test func saysWhereAndWho() async throws {
        let d = try Desk(), first = try await recording(d, "Nothing here.", "The build is green."),
            second = try await recording(d, "Another build.")
        try d.controller.name(first, .init(revision: 1, speaker: "s1", name: "Tom"))
        let all = try await d.controller.search.find(.init(text: "builds"))
        #expect(all.hits.map(\.recording).sorted() == [first, second].sorted() && !all.more && all.left == 0)
        let hit = try #require(all.hits.first { $0.recording == first })
        #expect(hit.speaker == "Tom" && hit.start == 10 && hit.line == 2 && hit.marks == [[4, 9]])
        #expect(try await texts(d, "build", person: "tom") == ["The build is green."])
        #expect(try await texts(d, "build", person: "you").isEmpty)
        #expect(try await texts(d, "build", recording: second) == ["Another build."])
        await #expect(throws: (any Error).self) { try await texts(d, "build", person: "Ann") }
        #expect(try await d.controller.search.find(.init(text: "build", limit: 1)).more)
        #expect(try await d.controller.search.find(.init(text: "build", from: Date() + 60)).hits.isEmpty)
    }

    @Test func aNewTranscriptReplacesTheOldAndADeletedTextIsGone() async throws {
        let d = try Desk(), id = try await recording(d, "The secret word is pineapple.")
        #expect(try await texts(d, "pineapple").count == 1)
        try d.controller.jobs.add(id)
        try d.engines.last!.succeed(lines: [
            .init(id: 1, track: "mic", speaker: "you", start: 0, end: 1, language: nil, text: "The word is mango.")
        ])
        try await d.wait("published") { (try? d.store.find(id).transcript?.revision) == 2 && d.state(id) == .done }
        #expect(try await texts(d, "pineapple").isEmpty)
        #expect(try await texts(d, "mango").count == 1)

        var isGone = false
        d.controller.delete(id) { _ in isGone = true }
        try await d.wait("deleted") { isGone }
        let file = try Data(contentsOf: d.store.indexFile)
        for word in ["pineapple", "mango", "ango"] { #expect(file.range(of: Data(word.utf8)) == nil) }
        #expect(try await texts(d, "mango").isEmpty)
    }

    @Test func aDamagedIndexIsMadeAgain() async throws {
        let d = try Desk()
        _ = try await recording(d, "The build is green.")
        #expect(try await texts(d, "build").count == 1)
        try Data("rubbish".utf8).write(to: d.store.indexFile)
        try d.restart()
        #expect(try await texts(d, "build").count == 1)
        // Also while the app runs.
        let file = try FileHandle(forWritingTo: d.store.indexFile)
        try file.write(contentsOf: Data(repeating: 7, count: Int(file.seekToEnd())))
        try file.seek(toOffset: 0)
        try file.write(contentsOf: Data(repeating: 7, count: 100_000))
        #expect(try await texts(d, "build").count == 1)
        // Somebody deletes it.
        try FileManager.default.removeItem(at: d.store.indexFile)
        #expect(try await texts(d, "build").count == 1)
        try await d.controller.search.rebuild()
        #expect(try await texts(d, "build").count == 1)
    }

    /// Looking through texts waits, but what is known can be found during a call.
    @Test func duringACallOnlyTheKnownIsSearched() async throws {
        let d = try Desk()
        _ = try await recording(d, "The build is green.")
        #expect(try await texts(d, "build").count == 1)
        _ = try d.controller.start()
        #expect(try await texts(d, "build").count == 1)
        try FileManager.default.removeItem(at: d.store.indexFile)
        #expect(try await d.controller.search.find(.init(text: "build")).left == 1)
        await #expect(throws: (any Error).self) { try await d.controller.search.rebuild() }
        await #expect(throws: (any Error).self) { try await texts(d, String(repeating: "build ", count: 31)) }
    }
}
