import Foundation
import Testing

@testable import AforesaidAgent
@testable import AforesaidCore

@MainActor @Suite struct TranslationTests {
    private func line(_ id: Int, _ text: String, _ start: Double) -> Transcript.Line {
        Transcript.Line(
            id: id, track: "remote", speaker: "s1", start: start, end: start + 1, language: LineBuilder.language(text), text: text)
    }
    private func shown(_ d: Desk, _ id: String) throws -> RecordingTranslations {
        try d.store.translations(id, live: d.controller.live.text(of: id))
    }
    /// A finished recording with this text.
    private func transcribed(_ d: Desk, _ lines: [Transcript.Line]) async throws -> String {
        let id = try d.record()
        try d.engines.last!.succeed(lines: lines)
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func asked(_ d: Desk) -> [String] { d.translating.asked.withLock { $0 } }

    @Test func whatIsSaidIsTranslatedAndAChangeCountsFromTheNextSentence() async throws {
        let d = try Desk(live: true)
        try d.controller.setPreferences(.init(translateTo: "ru"))
        let id = try d.controller.start().id, engine = try #require(d.engines.last), live: Live = d.controller.live
        var got: Set<String> = []
        #expect(live.watch(id, UUID()) { if case .translated(let t) = $0 { got.formUnion(t.values.map(\.text)) } })
        func say(_ line: Transcript.Line, _ state: LiveSegment.State = .done) {
            engine.say(EngineMessage(live: LiveSegment(track: "remote", from: line.start, end: line.end, state: state, lines: [line])))
        }
        say(line(1, "Good mor", 1), .speaking)
        say(line(1, "Good morning everybody.", 1), .naming)
        #expect(asked(d).isEmpty)
        say(line(1, "Good morning everybody.", 1))
        try await d.wait("translated") { got == ["ru: Good morning everybody."] }

        d.time += 10
        try d.controller.translate(id, to: "")
        say(line(12, "Nobody needs this one.", 12))
        say(line(9, "This one began before.", 9))  // the other side of the call, a moment late
        try await d.wait("translated") { got.contains("ru: This one began before.") }
        d.time += 10
        try d.controller.translate(id, to: "en")
        say(line(22, "Nothing to do here.", 22))
        say(line(24, "Это по-русски, друзья.", 24))
        try await d.wait("translated") { got.contains("en: Это по-русски, друзья.") }
        #expect(got.count == 3 && asked(d).count == 3)

        // The same words in the final text need no second translation.
        d.controller.stop(id)
        d.recorders.last!.finish()
        engine.end(0)
        d.pass(2)
        try d.engines.last!.succeed(lines: [
            line(1, "Good morning everybody.", 1), line(2, "Nobody needs this one.", 12), line(3, "Это по-русски, друзья.", 24)
        ])
        try await d.wait("complete") { (try? d.store.translationChoice(id))??.complete == 1 }
        #expect(try shown(d, id).transcript.mapValues(\.to) == [1: "ru", 3: "en"] && asked(d).count == 3)
        try await d.wait("copied") {
            (try? String(contentsOf: d.store.folder(id).appendingPathComponent("transcript.md"), encoding: .utf8))?
                .contains("> ru: Good morning everybody.") == true
        }
        // A new recording follows the setting, not the last recording.
        #expect(try d.store.translationChoice(d.controller.start().id)?.current == "ru")
    }

    @Test func aLateTranslationNeverStandsBesideOtherWords() async throws {
        let d = try Desk(live: true)
        try d.controller.setPreferences(.init(translateTo: "ru"))
        let id = try d.controller.start().id, engine = try #require(d.engines.last), live: Live = d.controller.live
        var got: Set<String> = []
        #expect(live.watch(id, UUID()) { if case .translated(let t) = $0 { got.formUnion(t.values.map(\.text)) } })
        d.translating.isHeld.withLock { $0 = true }
        let first = line(1, "The release goes out tomorrow.", 1), other = line(1, "Something else entirely.", 1)
        for l in [first, other] {
            engine.say(EngineMessage(live: LiveSegment(track: "remote", from: 1, end: 2, state: .done, lines: [l])))
        }
        d.translating.isHeld.withLock { $0 = false }
        try await d.wait("translated") { !got.isEmpty }
        #expect(got == ["ru: Something else entirely."])
    }

    @Test func aFinishedRecordingIsTranslatedAsAWholeAndGoesOnAfterACrash() async throws {
        let d = try Desk(), id = try await transcribed(d, [line(1, "First of all.", 0), line(2, "Second of all.", 2)])
        #expect(try shown(d, id).transcript.isEmpty && asked(d).isEmpty)
        d.translating.isHeld.withLock { $0 = true }
        try d.controller.translate(id, to: "ru")
        #expect(d.controller.translations.isWorking(on: id))
        try await d.wait("begun") { !asked(d).isEmpty }
        try d.restart()
        d.translating.isHeld.withLock { $0 = false }
        d.pass(1)
        try await d.wait("complete") { (try? d.store.translationChoice(id))??.complete == 1 }
        #expect(try shown(d, id).transcript.count == 2 && shown(d, id).left == 0)

        // Off hides it, and the same language again is only looked up.
        let before = asked(d).count
        try d.controller.translate(id, to: "")
        #expect(try shown(d, id).transcript.isEmpty)
        try d.controller.translate(id, to: "ru")
        #expect(try shown(d, id).transcript.count == 2)
        try await d.wait("done") { !d.controller.translations.isWorking(on: id) }
        #expect(asked(d).count == before)
        #expect(throws: (any Error).self) { try d.controller.translate(id, to: "no such") }
    }

    @Test func aMissingLanguageIsSaidOnceAndTriedAgainWhenItIsThere() async throws {
        let d = try Desk(), id = try await transcribed(d, [line(1, "First of all.", 0), line(2, "Second of all.", 2)])
        try d.controller.translate(id, to: "de")
        let t: Translations = d.controller.translations
        try await d.wait("given up") { !t.isWorking(on: id) }
        #expect(asked(d).count == 1)
        #expect(t.problem(for: id, try shown(d, id))?.contains("System Settings") == true)
        d.translating.languages.withLock { _ = $0.insert("de") }
        d.pass(70)
        try await d.wait("complete") { (try? d.store.translationChoice(id))??.complete == 1 }
        #expect(t.problem(for: id, try shown(d, id)) == nil)
    }

    /// What happens with one recording does not keep another from being translated.
    @Test func recordingsDoNotGetInEachOthersWay() async throws {
        let d = try Desk(), t: Translations = d.controller.translations
        let first = try await transcribed(d, [line(1, "First of all.", 0)]),
            second = try await transcribed(d, [line(1, "First of all.", 0)])
        try d.controller.translate(first, to: "de")
        try await d.wait("given up") { !t.isWorking(on: first) }
        // A call without translation, and another language for another recording.
        let call = try d.controller.start()
        d.controller.stop(call.id)
        d.recorders.last!.finish()
        #expect(!d.controller.isBusy)
        try d.controller.translate(second, to: "ru")
        try await d.wait("second") { (try? shown(d, second))?.left == 0 }
        d.translating.languages.withLock { _ = $0.insert("de") }
        d.pass(70)
        try await d.wait("first") { (try? shown(d, first))?.left == 0 }
    }

    @Test func aLateChoiceFromTheLivePageChangesNothing() async throws {
        let d = try Desk(), id = try await transcribed(d, [line(1, "First of all.", 0)])
        try d.controller.translate(id, to: "ru")
        #expect(throws: (any Error).self) { try d.controller.translate(id, to: "", isLive: true) }
        #expect(try d.store.translationChoice(id)?.current == "ru")
        let next = try d.controller.start().id
        d.controller.stop(next)
        #expect(throws: (any Error).self) { try d.controller.translate(next, to: "") }  // its sound is still being saved
        d.recorders.last!.finish()
        try d.controller.translate(next, to: "")
    }

    /// Thousands of the same sentence are one translation, and no deep chain of calls.
    @Test func theSameWordsAreTranslatedOnce() async throws {
        let d = try Desk(), id = try await transcribed(d, (1...20_000).map { line($0, "Yes, that is right.", Double($0)) })
        try d.controller.translate(id, to: "ru")
        try await d.wait("complete") { (try? d.store.translationChoice(id))??.complete == 1 }
        #expect(asked(d).count == 1)
    }

    @Test func aFailingSentenceIsTriedTwiceHoweverOftenItWasSaid() async throws {
        let d = try Desk(), id = try await transcribed(d, (1...9).map { line($0, "Yes, that is right.", Double($0)) })
        d.translating.fails.withLock { $0 = true }
        try d.controller.translate(id, to: "ru")
        let t: Translations = d.controller.translations
        try await d.wait("given up") { !t.isWorking(on: id) }
        #expect(asked(d).count == 2)
    }

    @Test func whatHangsIsGivenUpAndADeletedRecordingStaysDeleted() async throws {
        let d = try Desk(), id = try await transcribed(d, [line(1, "First of all.", 0), line(2, "Second of all.", 2)])
        let t: Translations = d.controller.translations
        d.translating.isHeld.withLock { $0 = true }
        try d.controller.translate(id, to: "ru")
        try await d.wait("begun") { asked(d).count == 1 }
        d.pass(31)
        try await d.wait("the next one") { asked(d).count == 2 }
        #expect(asked(d)[1].contains("Second"))
        var isGone = false
        d.controller.delete(id) { _ in isGone = true }
        try await d.wait("deleted") { isGone }
        d.translating.isHeld.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!t.isWorking(on: id) && !FileManager.default.fileExists(atPath: d.store.folder(id).path))
    }

    /// Nothing is lost if it cannot be saved, and it is not tried for ever.
    @Test func aFullDiskEndsTheWorkUntilTheUserAsksAgain() async throws {
        let d = try Desk(), id = try await transcribed(d, [line(1, "First of all.", 0)]), file = d.store.translatedFile(id)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try d.controller.translate(id, to: "ru")
        let t: Translations = d.controller.translations
        try await d.wait("given up") { !t.isWorking(on: id) }
        #expect(try asked(d).count == 1 && t.problem(for: id, shown(d, id)) != nil)
        try FileManager.default.removeItem(at: file)
        try d.controller.translate(id, to: "ru")
        try await d.wait("saved") { (try? shown(d, id))?.left == 0 }
    }
}
