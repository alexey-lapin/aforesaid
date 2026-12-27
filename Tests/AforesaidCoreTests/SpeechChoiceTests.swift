import AforesaidCore
import Foundation
import Testing

@Suite struct SpeechChoiceTests {
    private func line(_ speaker: String?, _ start: Double, _ words: Int, _ word: String = "word", track: String = "remote")
        -> Transcript.Line
    {
        let text = Array(repeating: word, count: words).joined(separator: " ")
        let who = speaker.map { #""speaker":"\#($0)","# } ?? ""
        let json = #"{"id":0,"track":"\#(track)",\#(who)"start":\#(start),"end":\#(start + 10),"text":"\#(text)"}"#
        return try! JSON.decoder.decode(Transcript.Line.self, from: Data(json.utf8))
    }
    private func decide(_ lines: [Transcript.Line], installed: Bool = true) -> SpeechDecision {
        SpeechChoice.automatic.decide(live: lines, isParakeetInstalled: installed)
    }
    private var group: [Transcript.Line] { [line("s1", 0, 60), line("s2", 10, 40), line("s1", 20, 10)] }

    @Test func aGroupInEnglishGoesToParakeet() {
        #expect(decide(group) == .init(.parakeet, .englishGroup))
        #expect(decide(group, installed: false) == .init(.gigaam, .notInstalled))
    }
    @Test func aChoiceIsAChoice() {
        #expect(SpeechChoice.gigaam.decide(live: group, isParakeetInstalled: true) == .init(.gigaam, .chosen))
        #expect(SpeechChoice.parakeet.decide(live: [], isParakeetInstalled: true) == .init(.parakeet, .chosen))
    }
    @Test func littleTextProvesNothing() {
        #expect(decide([]).why == .littleText)
        #expect(decide([line("s1", 0, 50), line("s2", 10, 49), line("s1", 20, 0)]).why == .littleText)
        // Your own words say nothing about the others, and numbers and signs are no words.
        #expect(decide([line("you", 0, 500, track: "mic"), line("s1", 5, 500, "12 –")]).why == .littleText)
    }
    @Test func someRussianIsFineButNotMuch() {
        #expect(decide(group + [line("s2", 30, 12, "да")]).others == .parakeet)
        #expect(decide(group + [line("s2", 30, 13, "да")]) == .init(.gigaam, .notEnglish))
        #expect(decide(group + [line("s2", 30, 13, "deployнуть")]).why == .notEnglish)  // mixed inside a word
        #expect(decide([line("s1", 0, 60, "café"), line("s2", 10, 60, "it's"), line("s1", 20, 1)]).others == .parakeet)
    }
    @Test func onePersonIsNoGroup() {
        #expect(decide([line("s1", 0, 200)]).why == .onePerson)
        #expect(decide([line("s1", 0, 200), line("s2", 10, 19), line("s1", 20, 5)]).why == .onePerson)
        #expect(decide([line("s1", 0, 200), line(nil, 10, 100), line("s1", 20, 5)]).why == .onePerson)
        // After an interruption the same person got another number.
        #expect(decide([line("s1", 0, 100), line("s2", 50, 100)]).why == .onePerson)
        #expect(decide([line("s1", 0, 100), line("s2", 9.9, 100)]).why == .onePerson)  // the end of a line is not exact
    }
    @Test func everyModelHasItsOwnFiles() {
        let places = ModelSet.all.flatMap { set in set.files.map { set.place($0, in: URL(fileURLWithPath: "/m")).path } }
        #expect(Set(places).count == places.count)
        #expect(Set(ModelSet.all.map(\.id)).count == ModelSet.all.count)
        #expect(ModelSet.all.allSatisfy { set in set.files.allSatisfy { $0.sha256.count == 64 && set.source($0).scheme == "https" } })
        // Removing an optional one deletes its folder.
        let optional = ModelSet.all.filter(\.isOptional)
        #expect(optional.allSatisfy { o in ModelSet.all.filter { $0.folder == o.folder }.count == 1 })
    }
}
