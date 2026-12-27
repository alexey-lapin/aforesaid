import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct LiveTextTests {
    private func part(_ track: String, _ from: Double, _ text: String, _ state: LiveSegment.State) throws -> EngineMessage {
        let line = #"{"id":0,"track":"\#(track)","start":\#(from),"end":\#(from + 1),"text":"\#(text)"}"#
        let lines = text.isEmpty ? [] : [try JSON.decoder.decode(Transcript.Line.self, from: Data(line.utf8))]
        return EngineMessage(live: LiveSegment(track: track, from: from, end: from + 1, state: state, lines: lines))
    }
    private func texts(_ t: LiveText) -> [String] { t.segments.flatMap { $0.lines.map(\.text) } }

    @Test func textIsPassedOnAndFinishedSentencesAreKept() async throws {
        let d = try Desk(live: true), id = try d.controller.start().id, engine = try #require(d.engines.last)
        #expect(engine.request.work == .live && d.controller.status.live == .starting)
        var events: [String] = []
        let live: Live = d.controller.live
        #expect(!live.watch("another", UUID()) { _ in })
        #expect(
            live.watch(id, UUID()) {
                switch $0 {
                case .all(let t): events.append("all \(t.segments.count)")
                case .segment(let s): events.append("\(s.state) \(s.lines.first?.text ?? "-")")
                case .quiet: break
                case .end: events.append("end")
                }
            })
        engine.say(try part("mic", 1, "Hel", .speaking))
        engine.say(try part("mic", 1, "Hello.", .done))
        engine.say(try part("remote", 3, "Good mor", .speaking))
        #expect(d.controller.status.live == .running)
        #expect(texts(live.text(of: id)) == ["Hello.", "Good mor"])
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.pass(2)
        #expect(d.engines.count == 1)  // the transcript waits for the last words
        engine.say(try part("remote", 3, "Good morning.", .done))
        engine.end(0)
        d.pass(1)
        #expect(events == ["all 0", "speaking Hel", "done Hello.", "speaking Good mor", "done Good morning.", "end"])
        #expect(d.engines.last!.request.work == .transcribe && d.engines.count == 2)
        try await d.wait("saved") { texts(d.store.liveText(id)) == ["Hello.", "Good morning."] }
        #expect(texts(live.text(of: id)) == ["Hello.", "Good morning."])
        #expect(d.controller.status.live == .off)
    }

    @Test func aCrashGoesOnAfterTheLastFinishedSentence() throws {
        let d = try Desk(live: true), id = try d.controller.start().id
        d.engines[0].say(try part("mic", 1, "Kept.", .done))
        d.engines[0].say(try part("mic", 5, "Lost wo", .speaking))
        d.engines[0].end(1)
        #expect(texts(d.controller.live.text(of: id)) == ["Kept."])
        d.pass(3)
        #expect(d.engines.count == 1)
        d.pass(3)
        #expect(d.engines.count == 2 && d.engines[1].request.from == ["mic": 2])
        d.engines[0].say(try part("mic", 9, "Too late", .done))  // of the program that crashed
        #expect(texts(d.controller.live.text(of: id)) == ["Kept."])
        for n in 1...2 {
            d.engines[n].end(1)
            d.pass(6)
        }
        #expect(d.engines.count == 3 && d.controller.status.live == .failed)
        #expect(d.controller.status.state == .recording)  // nothing of this touches the recording
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.pass(1)
        #expect(d.engines.last!.request.work == .transcribe)
    }

    @Test func aProgramThatHangsDoesNotHoldUpAnything() throws {
        let d = try Desk(live: true), id = try d.controller.start().id
        d.pass(61)
        #expect(d.engines[0].killed)  // no sign of life
        d.engines[0].end(9)
        d.pass(6)
        d.controller.stop(id)
        d.pass(30)
        #expect(!d.engines[1].killed)  // the recording is not complete yet
        d.recorders.last!.finish()
        d.pass(11)
        #expect(d.engines[1].killed)
        d.pass(1)
        #expect(d.engines.last!.request.work == .transcribe)
    }

    @Test func discardingAndTheNextCallEndItAtOnce() throws {
        let d = try Desk(live: true), first = try d.controller.start().id
        d.controller.stop(first, discard: true)
        #expect(d.engines[0].killed)
        d.recorders.last!.finish()
        #expect(!FileManager.default.fileExists(atPath: d.store.folder(first).path))
        let second = try d.controller.start().id
        d.controller.stop(second)
        let third = try d.controller.start().id
        #expect(d.engines[1].killed && !d.engines[2].killed)
        d.recorders[1].finish()  // the end of the second must not end the live text of the third
        d.pass(12)
        #expect(!d.engines[2].killed && d.controller.live.watch(third, UUID()) { _ in })
    }

    @Test func itCanBeSwitchedDuringACall() async throws {
        let d = try Desk(), id = try d.controller.start().id
        #expect(d.engines.isEmpty && d.controller.status.live == .off)
        try d.controller.setPreferences(.init(live: true))
        try #require(d.engines.last).say(try part("mic", 1, "One.", .done))
        try await d.wait("saved") { texts(d.store.liveText(id)) == ["One."] }
        try d.controller.setPreferences(.init(live: false))
        #expect(d.engines[0].killed)
        try d.controller.setPreferences(.init(live: true))
        #expect(d.engines[1].request.from == ["mic": 2] && texts(d.controller.live.text(of: id)) == ["One."])
    }

    @Test func liveTextIsNoReasonToDeleteTheSound() async throws {
        let d = try Desk(live: true), id = try d.controller.start().id
        d.engines[0].say(try part("mic", 1, "One.", .done))
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.engines[0].end(0)
        var m = try d.store.find(id)
        m.transcript = .init(state: .done)
        try d.store.save(m)
        #expect(!d.store.soundIsDue(m, days: 1, at: Date().addingTimeInterval(1e8)))
    }

    @Test func onlySoManyCanFollow() throws {
        let d = try Desk(live: true), id = try d.controller.start().id
        let live: Live = d.controller.live, first = UUID()
        #expect(live.watch(id, first) { _ in })
        for _ in 1..<Live.places { #expect(live.watch(id, UUID()) { _ in }) }
        #expect(!live.watch(id, UUID()) { _ in })
        live.forget(first)
        #expect(live.watch(id, UUID()) { _ in })
    }
}
