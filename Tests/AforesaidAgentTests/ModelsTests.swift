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

    @Test func aDownloadUsesTheHostThatIsSetWhenItStarts() throws {
        let d = try Desk()
        try d.controller.jobs.download(["voices"])
        #expect(d.engines[0].request.host == nil)
        d.engines[0].end(1)
        try d.controller.setPreferences(.init(modelHost: "https://a.example"))
        #expect(d.controller.preferences.modelHost == "https://a.example")
        try d.controller.jobs.download(["voices"])
        #expect(d.engines[1].request.host == "https://a.example")
        d.engines[1].end(1)
        try d.controller.jobs.download(["voices"], from: URL(fileURLWithPath: "/stick"))
        #expect(d.engines[2].request.host == nil)
    }

    @Test func aDownloadKeepsTheHostItWasAskedForWith() throws {
        let d = try Desk(models: false)
        try d.controller.setPreferences(.init(modelHost: "https://a.example"))
        try d.controller.downloadModels()
        try d.controller.downloadModels("parakeet")
        try d.controller.setPreferences(.init(modelHost: "https://b.example"))
        #expect(throws: APIError.self) { try d.controller.downloadModels() }  // not a yes that means the old one
        d.engines[0].say(.init(done: true))
        d.engines[0].end(0)
        #expect(d.engines[1].request.sets == ["parakeet"] && d.engines[1].request.host == "https://a.example")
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
        #expect(d.controller.status.work.downloading == ["parakeet"] && d.controller.status.work.models == .waiting)
        d.engines[0].say(.init(error: "Disk full"))
        d.engines[0].end(1)
        #expect(d.controller.status.work.models == .downloading)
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

@MainActor @Suite struct ModelFolderTests {
    /// A folder as it comes from another computer, or by hand from the internet.
    private func folder(_ d: Desk) throws -> URL {
        let url = d.store.root.appendingPathComponent("stick")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    @discardableResult private func add(_ d: Desk, _ folder: URL) async throws -> [String] {
        try await withCheckedThrowingContinuation { done in d.controller.importModels(from: folder) { done.resume(with: $0) } }
    }

    @Test func onlyCompleteModelsAreCopiedAndNothingIsDownloaded() async throws {
        let d = try Desk(models: false), stick = try folder(d)
        for set in ModelSet.needed { try d.install(set, in: stick) }
        // One with a missing part.
        try d.install(.parakeet, in: stick)
        try FileManager.default.removeItem(at: ModelSet.parakeet.place(ModelSet.parakeet.files[3], in: stick))  // others have its size
        #expect(Set(try await add(d, stick)) == Set(ModelSet.needed.map(\.id)))
        #expect(d.controller.status.work.downloadProblems["parakeet"]?.contains("not complete") == true)
        let request = d.engines[0].request
        #expect(request.work == .download && request.folder == stick)
        #expect(Set(request.sets ?? []) == Set(ModelSet.needed.map(\.id)))
    }

    @Test func aDownloadThatWaitsKeepsItsOwnSource() async throws {
        let d = try Desk(models: false), stick = try folder(d)
        try d.install(.gigaam, in: stick)
        try d.controller.downloadModels("parakeet")
        try await add(d, stick)
        try d.controller.downloadModels()  // the later wish counts, also for the one from the folder
        d.engines[0].say(.init(done: true))
        d.engines[0].end(0)
        #expect(d.engines[0].request.folder == nil && d.engines[1].request.folder == nil)
        #expect(Set(d.engines[1].request.sets ?? []) == Set(ModelSet.standard.map(\.id)))
    }

    @Test func namesDoNotMatterButSomethingMustBeThere() async throws {
        let d = try Desk(models: false), stick = try folder(d)
        await #expect(throws: (any Error).self) { try await add(d, stick) }
        await #expect(throws: (any Error).self) { try await add(d, stick.appendingPathComponent("gone")) }
        for (n, file) in ModelSet.gigaam.files.enumerated() {
            let url = stick.appendingPathComponent("download (\(n))")
            #expect(
                FileManager.default.createFile(atPath: url.path, contents: Data(file.sha256.utf8))
                    && truncate(url.path, off_t(file.bytes)) == 0)
        }
        #expect(d.engines.isEmpty)
        try await add(d, stick)
        #expect(d.engines[0].request.sets == ["gigaam"])
    }

    @Test func whatIsBeingDownloadedIsNotTakenFromAFolder() async throws {
        let d = try Desk(models: false), stick = try folder(d)
        try d.install(.gigaam, in: stick)
        try d.controller.downloadModels()
        await #expect(throws: APIError.self) { try await add(d, stick) }
        d.engines[0].say(.init(error: "No network"))
        d.engines[0].end(1)
        try await add(d, stick)
        #expect(d.engines[1].request.folder == stick && d.controller.status.work.downloadProblems["gigaam"] == nil)
    }

    @Test func whatIsMissingCanComeFromAnotherFolder() async throws {
        let d = try Desk(models: false), stick = try folder(d), file = ModelSet.gigaam.files.min { $0.bytes < $1.bytes }!
        try d.install(.gigaam)
        try d.install(.gigaam, in: stick)
        try FileManager.default.removeItem(at: ModelSet.gigaam.place(file, in: d.store.models))
        for other in ModelSet.gigaam.files where other.path != file.path {
            try FileManager.default.removeItem(at: ModelSet.gigaam.place(other, in: stick))
        }
        #expect(try await add(d, stick) == ["gigaam"])
    }

    @Test func aDamagedFileInPlaceDoesNotCount() async throws {
        let d = try Desk(models: false), stick = try folder(d), files = ModelSet.gigaam.files
        try d.install(.gigaam)
        try d.install(.gigaam, in: stick)
        try FileManager.default.removeItem(at: ModelSet.gigaam.place(files[1], in: stick))
        let damaged = ModelSet.gigaam.place(files[1], in: d.store.models)
        try Data(count: files[1].bytes).write(to: damaged)
        await #expect(throws: StorageError.self) { try await add(d, stick) }
    }

    @Test func anOptionalModelCanBeAddedDuringACall() async throws {
        let d = try Desk(live: true), stick = try folder(d)
        for set in ModelSet.all { try d.install(set, in: stick) }
        for set in ModelSet.standard { try d.install(set) }
        _ = try d.controller.start()
        #expect(try await add(d, stick) == ["parakeet"])
        #expect(!d.engines[0].killed)
    }

    @Test func onlyOneWindowAsksAtATime() throws {
        let d = try Desk()
        d.holdsWindow = true
        try d.controller.approval.modelFolder { _ in }
        #expect(throws: APIError.self) { try d.controller.approval.modelFolder { _ in } }
        #expect(throws: APIError.self) { try d.controller.approval.ask(.command("cat")) { _ in } }
        d.window?(nil)
        try d.controller.approval.modelFolder { _ in }
    }

    @Test func nothingIsFetchedWhileLiveTextRunsWithoutTheVoices() throws {
        let d = try Desk(live: true)
        for set in ModelSet.needed { try d.install(set) }
        _ = try d.controller.start()
        #expect(throws: APIError.self) { try d.controller.downloadModels() }
        #expect(d.engines.count == 1 && !d.engines[0].killed)
    }

    @Test func aPartOfAnOptionalModelIsRepairedToo() throws {
        let d = try Desk()
        try d.install(.parakeet)
        try FileManager.default.removeItem(at: ModelSet.parakeet.place(ModelSet.parakeet.files[0], in: d.store.models))
        try d.controller.downloadModels()
        let work = d.controller.status.work
        #expect((work.downloading + work.toDownload).contains("parakeet"))
    }

    @Test func liveTextIsNotInterrupted() async throws {
        let d = try Desk(live: true), stick = try folder(d)
        for set in ModelSet.standard {
            try d.install(set)
            try d.install(set, in: stick)
        }
        _ = try d.controller.start()
        await #expect(throws: APIError.self) { try await add(d, stick) }
        #expect(d.engines.count == 1 && !d.engines[0].killed)
    }
}
