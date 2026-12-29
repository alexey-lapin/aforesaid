import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct JobsTests {
    @Test func aTranscriptIsMadeAfterEachRecording() async throws {
        let d = try Desk()
        let id = try d.record()
        #expect(d.state(id) == .running)
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done }
        #expect(d.store.transcripts(id) == [1])
        #expect(d.told.last == "Transcript ready")
    }

    @Test func aRecordingGoesFirst() async throws {
        let d = try Desk()
        let id = try d.record()
        let call = try d.controller.start().id
        #expect(d.engines[0].stopped)
        #expect(d.state(id) == .queued)
        try d.engines[0].succeed()  // too late: it was told to stop
        d.pass(5)
        #expect(d.engines.count == 1)
        #expect(d.store.transcripts(id).isEmpty)
        d.controller.stop(call)
        d.recorders[1].finish()
        d.pass(1)
        #expect(d.engines.count == 2)
        #expect(d.engines[1].request.recording == id)
        #expect(d.engines[1].request.job != d.engines[0].request.job)
    }

    /// The call begins in the moment between the end of the program and saving its result.
    @Test func aCallThatBeginsDuringSavingLosesNothing() async throws {
        let d = try Desk()
        let id = try d.record(), disk = DispatchSemaphore(value: 0)
        d.controller.jobs.background.async { disk.wait() }
        defer { disk.signal() }
        try d.engines[0].succeed()
        _ = try d.controller.start()
        #expect(d.state(id) == .running && d.store.transcripts(id).isEmpty)
        disk.signal()
        try await d.wait("published") { d.state(id) == .done }
        #expect(d.store.transcripts(id) == [1])
        #expect(d.recorders.count == 2 && !d.recorders[1].isStopping)
        d.pass(3)
        #expect(d.engines.count == 1)
    }

    @Test func anEventOfAnOlderRunIsIgnored() throws {
        let d = try Desk()
        let id = try d.record()
        d.engines[0].end(1)
        #expect(d.engines.count == 2)
        try d.engines[0].succeed()
        d.engines[0].say(.init(progress: 0.9))
        #expect(d.state(id) == .running)
        #expect(d.controller.status.work.progress == nil)
    }

    @Test func aFailureIsTriedOnceMore() throws {
        let d = try Desk()
        let id = try d.record()
        d.engines[0].end(9)
        d.engines[1].say(.init(error: "Broken"))
        d.engines[1].end(1)
        d.pass(3)
        #expect(d.engines.count == 2)
        #expect(d.state(id) == .failed)
        #expect(try d.store.find(id).transcript?.problem == "Broken")
    }

    @Test func cancellingWinsOverALateResult() throws {
        let d = try Desk()
        let id = try d.record()
        var done = false
        d.controller.jobs.cancel(id) { _ in done = true }
        #expect(!done && d.engines[0].stopped)
        try d.engines[0].succeed()
        #expect(done)
        #expect(d.state(id) == .cancelled)
        #expect(d.store.transcripts(id).isEmpty)
        d.pass(3)
        #expect(d.engines.count == 1)
    }

    @Test func quittingWaitsForADeletion() async throws {
        let d = try Desk(), id = try d.record()
        d.controller.delete(id) { _ in }
        #expect(d.controller.hasToFinish)  // the program that writes the transcript has not ended yet
        var mayEnd = false
        d.controller.finishBeforeQuitting { mayEnd = true }
        #expect(!mayEnd)
        d.engines[0].end(3)
        try await d.wait("deleted") { mayEnd }
        #expect(!FileManager.default.fileExists(atPath: d.store.folder(id).path) && !d.controller.hasToFinish)
    }

    @Test func deletingWaitsForTheProgramAndForSaving() async throws {
        let d = try Desk()
        let id = try d.record()
        var done = false
        d.controller.delete(id) { _ in done = true }
        #expect(FileManager.default.fileExists(atPath: d.store.folder(id).path))
        d.engines[0].end(3)
        #expect(!FileManager.default.fileExists(atPath: d.store.folder(id).path))
        try await d.wait("done") { done }

        let other = try d.record()
        try d.engines[1].succeed()
        done = false
        d.controller.delete(other) { _ in done = true }
        #expect(!done)
        try await d.wait("deleted") { done }
        #expect(!FileManager.default.fileExists(atPath: d.store.folder(other).path))
    }

    @Test func aStuckProgramIsEnded() throws {
        let d = try Desk()
        try d.record()
        d.pass(599)
        #expect(!d.engines[0].killed)
        d.engines[0].say(.init(progress: 0.5))
        d.pass(599)
        #expect(!d.engines[0].killed)
        d.pass(3)
        #expect(d.engines[0].killed)
    }

    @Test func aCrashAfterSavingDoesNotRepeatTheWork() async throws {
        let d = try Desk()
        let id = try d.record()
        let running = try d.store.find(id)
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done }
        try d.store.save(running)  // the note about it was lost
        try d.restart()
        d.pass(2)
        #expect(d.state(id) == .done)
        #expect(d.engines.count == 1)
    }

    @Test func nothingRunsWithoutModels() throws {
        let d = try Desk(models: false)
        let id = try d.record()
        d.pass(3)
        #expect(d.engines.isEmpty && d.state(id) == .queued)
        // Work of others, such as a sound file being made. A download must leave it alone.
        let other = d.store.work.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: d.store.work, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: other)
        defer { #expect(FileManager.default.fileExists(atPath: other.path)) }
        try d.controller.downloadModels()
        #expect(d.engines[0].request.work == .download)
        #expect(d.controller.status.work.models == .downloading)
        d.engines[0].say(.init(error: "No network"))
        d.engines[0].end(1)
        #expect(d.controller.status.work.problem == "No network")
    }
}

/// Small scripts stand in for the engine.
@MainActor @Suite struct EngineProcessTests {
    private func run(_ script: String, then act: (EngineProcess) -> Void = { _ in }) async throws -> [EngineEvent] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
        try Data(("#!/bin/bash\n" + script).utf8).write(to: url)
        chmod(url.path, 0o700)
        defer { try? FileManager.default.removeItem(at: url) }
        var events: [EngineEvent] = []
        let p = try EngineProcess(url, EngineRequest(work: .download, models: URL(fileURLWithPath: "/m"))) { events.append($0) }
        act(p)
        for _ in 0..<1000 {
            if case .ended = events.last { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        return events
    }

    @Test func everythingItSaidArrivesBeforeTheEnd() async throws {
        let events = try await run(
            #"read -r r; [[ "$r" == *download* ]] || exit 9; printf '{"progress":0.'; sleep 0.1; printf '5}\nnoise\n{"done":true}\n'"#)
        #expect(events == [.message(.init(progress: 0.5)), .message(.init(done: true)), .ended(0)])
    }
    @Test func closingItsInputEndsIt() async throws {
        #expect(try await run("while read -r r; do :; done; exit 3") { $0.stop() } == [.ended(3)])
    }
    @Test func aStubbornProgramIsKilled() async throws {
        #expect(try await run("exec sleep 30") { $0.stop() } == [.ended(9)])
    }
    /// Without protection, this would end the whole app.
    @Test func aProgramThatEndsWithoutReadingIsOnlyAFailure() async throws {
        let long = URL(fileURLWithPath: "/" + String(repeating: "m", count: 300_000))
        var events: [EngineEvent] = []
        let p = try EngineProcess(URL(fileURLWithPath: "/usr/bin/false"), EngineRequest(work: .download, models: long)) {
            events.append($0)
        }
        for _ in 0..<500 where events.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(events == [.ended(1)] && !p.isRunning)
    }
    @Test func aHelperLeftBehindDoesNotKeepItAlive() async throws {
        weak var gone: EngineProcess?
        #expect(try await run("sleep 9 & exit 0") { gone = $0 } == [.ended(0)])
        for _ in 0..<300 where gone != nil { try await Task.sleep(for: .milliseconds(10)) }  // the helper lives longer
        #expect(gone == nil)
    }
    @Test func aMissingProgramIsAnError() {
        #expect(throws: (any Error).self) {
            _ = try EngineProcess(URL(fileURLWithPath: "/nowhere"), EngineRequest(work: .download, models: URL(fileURLWithPath: "/m"))) {
                _ in
            }
        }
    }
}
