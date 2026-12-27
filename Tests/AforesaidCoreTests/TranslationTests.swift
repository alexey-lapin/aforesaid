import Foundation
import Testing

@testable import AforesaidCore

@Suite struct TranslationTests {
    private func line(_ text: String, at start: Double = 0, id: Int = 1, echo: Bool = false) -> Transcript.Line {
        Transcript.Line(
            id: id, track: "remote", speaker: "s1", start: start, end: start + 1, language: LineBuilder.language(text), text: text,
            flags: echo ? [.echo] : nil)
    }

    @Test func onlyWhatNeedsItIsTranslated() {
        func source(_ text: String, _ to: String) -> String? { Translating.source(of: line(text), to: to) }
        #expect(source("The build is green.", "ru") == "en" && source("Всё готово сегодня.", "en") == "ru")
        #expect(source("Всё готово сегодня.", "ru") == nil && source("The build is green.", "en") == nil)
        #expect(
            source("Отправь release notes завтра at five.", "ru") == "en" && source("Отправь release notes завтра at five.", "en") == "ru")
        #expect(source("Всё готово.", "de") == "ru" && source("Отправь release notes завтра.", "de") != nil)
        for short in ["Угу.", "Teams", "2026", "20 26"] { #expect(source(short, "en") == nil && source(short, "ru") == nil) }
        #expect(Translating.source(of: line("The build is green.", echo: true), to: "ru") == nil)
        #expect(throws: (any Error).self) { try Translating.checked("../x") }
    }

    @Test func aSentenceKeepsTheChoiceFromItsBeginning() {
        var c = TranslationChoice(to: "ru")
        c.change(to: "de", from: 10)
        c.change(to: nil, from: 20)
        #expect([0, 9.9, 10, 19, 20, 99].map { c.target(at: $0) } == ["ru", "ru", "de", "de", nil, nil])
        c.change(to: "en", from: 20)  // changed his mind at once
        #expect(c.changes.count == 3 && c.target(at: 20) == "en")
        c.complete = 1
        c.change(to: "en", from: 30)
        #expect(c.changes.count == 3 && c.complete == nil)
    }

    @Test func aTranslationBelongsToItsWords() {
        let known = [Translated.Key("The build is green.", to: "ru"): "Сборка зелёная."]
        let found = Store.match(
            [line("The build is green."), line("The build is", at: 2, id: 2), line("The build is green.", at: 3, id: 3)],
            TranslationChoice(to: "ru"), known)
        #expect(found.found.mapValues(\.text) == [1: "Сборка зелёная.", 3: "Сборка зелёная."])
        #expect(found.missing.map(\.id) == [2])
    }
}
