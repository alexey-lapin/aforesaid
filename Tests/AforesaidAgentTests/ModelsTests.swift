import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct ModelsTests {
    /// What was heard in a call of two others who speak English.
    private func talk() throws -> [EngineMessage] {
        try [("s1", 0), ("s2", 10), ("s1", 20)].map { speaker, start in
            let text = Array(repeating: "word", count: 50).joined(separator: " ")
            let json = #"{"id":0,"track":"remote","speaker":"\#(speaker)","start":\#(start),"end":\#(start + 9),"text":"\#(text)"}"#
            let line = try JSON.decoder.decode(Transcript.Line.self, from: Data(json.utf8))
            return EngineMessage(
                live: LiveSegment(track: "remote", from: Double(start), end: Double(start + 9), state: .done, lines: [line]))
        }
    }
    private func choose(_ d: Desk, _ speech: SpeechChoice) throws { try d.controller.setPreferences(.init(speech: speech)) }

    @Test func theLiveTextDecidesWhoWritesTheTranscript() async throws {
        let d = try Desk(live: true)
        try d.install(.parakeet)
        let id = try d.controller.start().id
        for message in try talk() { d.engines[0].say(message) }
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.engines[0].say(.init(done: true))
        d.engines[0].end(0)
        d.pass(1)
        try await d.wait("begun") { d.engines.count == 2 }
        #expect(d.engines[1].request.speech == .init(.parakeet, .englishGroup))
        try d.engines[1].succeed()
        try await d.wait("published") { d.state(id) == .done }
        #expect(try d.store.transcript(id, 1).speech == .init(.parakeet, .englishGroup))
        #expect(try d.store.files(id, .forGood, at: Date()).speech?.hasPrefix("Parakeet Ultra, because") == true)
    }

    @Test func aChoiceCountsForOneTranscriptAndForTryingAgain() async throws {
        let d = try Desk()
        try d.install(.parakeet)
        try choose(d, .gigaam)
        let id = try d.record()
        #expect(d.engines[0].request.speech == .init(.gigaam, .chosen))
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done }
        try d.controller.jobs.add(id, .parakeet)
        for n in 1...2 {  // fails, and is tried once more by itself
            #expect(d.engines[n].request.speech == .init(.parakeet, .chosen))
            d.engines[n].end(1)
            d.pass(1)
        }
        #expect(d.state(id) == .failed)
        try d.controller.jobs.add(id)
        #expect(d.engines[3].request.speech == .init(.parakeet, .chosen))
        try d.engines[3].succeed()
        try await d.wait("published") { d.state(id) == .done }
        try d.controller.jobs.add(id)
        #expect(d.engines[4].request.speech == .init(.gigaam, .chosen))
    }

    @Test func whatIsNotInstalledCannotBeChosen() async throws {
        let d = try Desk(), id = try d.record()
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done }
        #expect(!d.controller.status.work.hasParakeet)
        #expect(throws: APIError.self) { try choose(d, .parakeet) }
        #expect(throws: APIError.self) { try d.controller.jobs.add(id, .parakeet) }
        #expect(d.controller.settings.speech == .automatic && d.state(id) == .done)
    }

    @Test func aModelThatWentAwayIsSaidAndNotReplacedSilently() throws {
        let d = try Desk()
        try d.install(.parakeet)
        try choose(d, .parakeet)
        try FileManager.default.removeItem(at: d.store.models.appendingPathComponent(ModelSet.parakeet.folder))
        let id = try d.record()
        #expect(d.engines.isEmpty && d.state(id) == .failed)
        #expect(try d.store.find(id).transcript?.problem?.contains("not installed") == true)
    }

    @Test func theOptionalModelIsDownloadedAndRemovedAlone() throws {
        let d = try Desk(live: true)
        #expect(throws: (any Error).self) { try d.controller.downloadModels("gigaam") }
        _ = try d.controller.start()
        try d.controller.downloadModels("parakeet")
        let run = try #require(d.engines.last)
        #expect(run.request.work == .download && run.request.sets == ["parakeet"])
        // The live text goes on meanwhile.
        #expect(!d.engines[0].stopped && !d.engines[0].killed)
        #expect(d.controller.status.work.models == .ready && d.controller.status.work.downloading == ["parakeet"])
        #expect(throws: APIError.self) { try d.controller.removeModel("parakeet") }
        try d.install(.parakeet)
        run.say(.init(done: true))
        run.end(0)
        #expect(d.controller.status.work.hasParakeet && d.controller.status.work.downloading.isEmpty)
        #expect(throws: (any Error).self) { try d.controller.removeModel("speakers") }
        try d.controller.removeModel("parakeet")
        #expect(!d.controller.status.work.hasParakeet && d.store.hasModels)
    }

    @Test func whatWasDecidedStaysWhenItIsTriedAgain() throws {
        let d = try Desk()
        try d.install(.parakeet)
        try choose(d, .parakeet)
        let id = try d.record()
        try choose(d, .gigaam)
        for n in 0...1 {
            d.engines[n].end(1)
            d.pass(1)
        }
        #expect(d.state(id) == .failed)
        try d.controller.jobs.add(id)
        #expect(d.engines[2].request.speech?.others == .parakeet)
        // The model disappears while a call has pushed the transcript aside.
        d.controller.jobs.makeRoom()
        let file = ModelSet.parakeet.place(ModelSet.parakeet.files[0], in: d.store.models)
        try FileManager.default.removeItem(at: file)
        d.engines[2].end(3)
        d.pass(1)
        #expect(d.engines.count == 3 && d.state(id) == .failed)
        #expect(throws: APIError.self) { try d.controller.jobs.add(id) }
        try d.controller.jobs.add(id, .automatic)
        #expect(d.engines[3].request.speech == .init(.gigaam, .notInstalled))
    }

    @Test func cancellingCountsWhileACallPushesTheTranscriptAside() throws {
        let d = try Desk(), id = try d.record()
        d.controller.jobs.makeRoom()
        var isDone = false
        d.controller.jobs.cancel(id) { _ in isDone = true }
        d.engines[0].end(3)
        d.pass(3)
        #expect(isDone && d.engines.count == 1 && d.state(id) == .cancelled)
        #expect(d.controller.status.work.queued.isEmpty)
    }

    @Test func removingLeavesTheFilesOfOthersAlone() throws {
        let d = try Desk()
        try d.install(.parakeet)
        let note = d.store.models.appendingPathComponent(ModelSet.parakeet.folder).appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: note)
        try d.controller.removeModel("parakeet")
        #expect(try FileManager.default.contentsOfDirectory(atPath: note.deletingLastPathComponent().path) == ["notes.txt"])
        try FileManager.default.removeItem(at: note)
        try d.install(.parakeet)
        try d.controller.removeModel("parakeet")
        #expect(!FileManager.default.fileExists(atPath: note.deletingLastPathComponent().path))
    }

    @Test func eachDownloadHasItsOwnResult() async throws {
        let d = try Desk(), id = try d.record()
        try d.controller.downloadModels("parakeet")
        d.engines[0].say(.init(progress: 0.7))
        var work = d.controller.status.work
        #expect(work.recording == id && work.downloading.isEmpty && work.toDownload == ["parakeet"])
        try d.controller.downloadModels()
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done && d.engines.count == 2 }
        // The needed ones first and alone.
        let first = try #require(d.engines.last)
        #expect(first.request.sets == ModelSet.standard.map(\.id).sorted())
        first.say(.init(error: "No network"))
        first.end(1)
        d.engines.last!.say(.init(done: true))
        d.engines.last!.end(0)
        work = d.controller.status.work
        #expect(work.problem == "No network" && work.downloadProblems["parakeet"] == nil && work.downloadProblems["gigaam"] == "No network")
    }

    @Test func checkingIncludesTheOptionalModelAndWaitsForTheCall() throws {
        let d = try Desk(live: true)
        for set in ModelSet.all { try d.install(set) }
        let id = try d.controller.start().id
        #expect(throws: APIError.self) { try d.controller.downloadModels() }
        #expect(d.engines.count == 1 && !d.engines[0].killed)
        d.controller.stop(id)
        d.recorders.last!.finish()
        d.engines[0].say(.init(done: true))
        d.engines[0].end(0)
        try d.controller.downloadModels()
        let work = d.controller.status.work
        #expect(Set(work.downloading + work.toDownload) == Set(ModelSet.all.map(\.id)))
    }

    @Test func progressBelongsToWhatIsRunning() throws {
        let d = try Desk()
        try d.controller.downloadModels("parakeet")
        d.engines[0].say(.init(progress: 0.7))
        try d.controller.downloadModels()
        #expect(d.controller.status.work.downloading == ["parakeet"] && !d.controller.status.work.isGettingStandard)
        d.engines[0].say(.init(error: "Disk full"))
        d.engines[0].end(1)
        #expect(d.controller.status.work.isGettingStandard)
        d.engines[1].say(.init(error: "No network"))
        d.engines[1].end(1)
        let problems = d.controller.status.work.downloadProblems
        #expect(problems["parakeet"] == "Disk full" && problems["gigaam"] == "No network")
    }

    @Test func removingNeverDeletesAFolderInPlaceOfAFile() throws {
        let d = try Desk()
        let place = d.store.models.appendingPathComponent(ModelSet.parakeet.folder).appendingPathComponent("parakeet_vocab.json")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: place.appendingPathComponent("test.txt"))
        #expect(throws: (any Error).self) { try d.controller.removeModel("parakeet") }
        #expect(FileManager.default.fileExists(atPath: place.appendingPathComponent("test.txt").path))
    }

    @Test func aRefusedChangeChangesNothing() throws {
        let d = try Desk(), before = d.opensAtLogin
        #expect(throws: APIError.self) { try d.controller.setPreferences(.init(speech: .parakeet, openAtLogin: !before)) }
        #expect(d.opensAtLogin == before)
    }

    @Test func aModelInUseStays() async throws {
        let d = try Desk()
        try d.install(.parakeet)
        try choose(d, .parakeet)
        #expect(throws: APIError.self) { try d.controller.removeModel("parakeet") }
        let id = try d.record()
        try choose(d, .automatic)
        #expect(throws: APIError.self) { try d.controller.removeModel("parakeet") }  // the running one was begun with it
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done }
        try d.controller.removeModel("parakeet")
        #expect(!d.controller.status.work.hasParakeet)
    }
}
