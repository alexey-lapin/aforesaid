import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct ControllerTests {
    @Test func aNewInstallationOnlyRecordsWhatIsAskedFor() throws {
        let d = try Desk()
        try d.addTeams()
        d.calls = [Desk.teams, "iphone"]
        d.pass(30)
        #expect(d.recorders.isEmpty && d.controller.status.state == .off)
        try d.controller.setAutomatic(.init(on: true))  // no app is chosen yet
        d.pass(30)
        #expect(d.recorders.isEmpty && d.controller.status.state == .off)
        d.controller.stop(try d.controller.start().id)
        #expect(d.recorders[0].source.programs.isEmpty)  // only the microphone
        let call = try d.controller.start(.init(app: Desk.teams))
        #expect(call.app == Desk.teams && d.recorders[1].source.programs == ["com.microsoft.teams2"])
    }

    @Test func aButtonNeverRecordsSomethingElseThanItSaid() throws {
        let d = try Desk()
        try d.addTeams(chosen: true)
        #expect(throws: (any Error).self) { try d.controller.start(.init(chosen: [])) }  // it said "Record Microphone"
        #expect(throws: (any Error).self) { try d.controller.start(.init(app: Desk.teams, inCall: true)) }  // there is no call
        #expect(d.recorders.isEmpty)
        d.controller.stop(try d.controller.start(.init(chosen: [Desk.teams])).id)
        #expect(d.recorders[0].source.programs == ["com.microsoft.teams2"])
    }

    @Test func aCallThatHasJustGoneIsNotRecordedForever() throws {
        let d = try Desk()
        try d.addTeams()
        d.calls = [Desk.teams]
        d.pass(1)
        d.calls = []
        d.pass(3)
        #expect(try d.controller.start(.init(app: Desk.teams, inCall: true)).app == Desk.teams)
        d.pass(20)
        #expect(d.recorders[0].isStopping)
    }

    @Test func stoppingTheMicrophoneLeavesOtherCallsAlone() throws {
        let d = try Desk()
        try d.addTeams()
        d.calls = [Desk.teams]
        d.pass(1)
        d.controller.stop(try d.controller.start().id)
        try d.recordCalls(in: Desk.teams)
        d.pass(1)
        #expect(d.recorders.count == 2 && d.recorders[1].source.programs == ["com.microsoft.teams2"])
    }

    @Test func aChosenCallCanBeRecordedByHandWhileAutomaticIsOff() throws {
        let d = try Desk()
        try d.addTeams(chosen: true)
        d.calls = [Desk.teams]
        d.pass(5)
        #expect(d.recorders.isEmpty)
        #expect(try d.controller.start().app == Desk.teams)
    }

    @Test func aCallIsRecordedUntilItEnds() throws {
        let d = try Desk()
        try d.recordCalls(in: Desk.teams)
        d.calls = [Desk.teams]
        d.pass(1)
        #expect(d.recorders.first?.source.programs == ["com.microsoft.teams2"])
        #expect(try d.store.find("current").app == Desk.teams)
        d.calls = []
        d.pass(20)
        #expect(d.recorders[0].isStopping)
        d.recorders[0].finish()
        let m = try d.store.find("latest")
        #expect(m.state == .recorded && m.stoppedBecause == "the call ended" && m.heardRemote)
    }

    @Test func aSlowStopDoesNotDelayTheNextRecording() throws {
        let d = try Desk()
        let first = try d.controller.start().id
        d.controller.stop(first)
        let second = try d.controller.start().id
        #expect(d.recorders.count == 2)
        d.recorders[0].finish()
        #expect(try d.store.find(first).state == .recorded)
        #expect(try d.store.find(second).state == .recording)
        #expect(d.controller.status.recording?.id == second)
    }

    @Test func aCommandForAnOldRecordingDoesNotTouchTheNewOne() throws {
        let d = try Desk()
        let old = try d.record(), new = try d.controller.start().id
        var refused = false
        d.controller.stop(old, discard: true) { if case .failure = $0 { refused = true } }
        #expect(refused)
        #expect(throws: (any Error).self) { try d.controller.setPaused(old, true) }
        #expect(!d.recorders[1].isStopping && !d.recorders[1].pauseWanted)
        #expect(d.controller.status.recording?.id == new)
    }

    @Test func discardLeavesNothing() throws {
        let d = try Desk()
        let id = try d.controller.start().id
        d.controller.stop(id, discard: true)
        d.recorders[0].finish()
        #expect(try d.store.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: d.store.folder(id).path))
        #expect(d.engines.isEmpty)
    }

    @Test func sleepEndsTheRecordingAndWakingStartsANewOne() throws {
        let d = try Desk()
        try d.recordCalls(in: Desk.teams)
        d.calls = [Desk.teams]
        d.pass(1)
        d.controller.willSleep()
        #expect(d.recorders[0].isStopping)
        d.pass(5)  // the Mac takes a moment to fall asleep
        #expect(d.recorders.count == 1)
        d.recorders[0].finish()
        #expect(try d.store.find("latest").stoppedBecause == "the computer went to sleep")
        d.controller.didWake()
        d.pass(1)
        #expect(d.recorders.count == 2)
    }

    @Test func aPausedCallIsNotRecordedAfterWaking() throws {
        let d = try Desk()
        try d.recordCalls(in: Desk.teams)
        d.calls = [Desk.teams]
        d.pass(1)
        try d.controller.setPaused(try d.store.find("current").id, true)
        d.controller.willSleep()
        d.recorders[0].finish()
        d.controller.didWake()
        d.pass(5)
        #expect(d.recorders.count == 1)
    }

    @Test func aRecordingThatCannotBeSavedIsSavedLater() throws {
        let d = try Desk()
        let id = try d.controller.start().id, folder = d.store.folder(id).path
        d.controller.stop(id)
        #expect(chmod(folder, 0o500) == 0)
        d.recorders[0].finish()
        #expect(chmod(folder, 0o700) == 0)
        #expect(try d.store.find(id).state == .recording)
        #expect(d.engines.isEmpty)
        d.pass(10)
        #expect(try d.store.find(id).state == .recorded)
        #expect(d.engines.count == 1)
    }

    @Test func aFullDiskEndsTheRecordingAndDoesNotRestartIt() throws {
        let d = try Desk()
        try d.recordCalls(in: Desk.teams)
        d.calls = [Desk.teams]
        d.pass(1)
        d.recorders[0].snapshot.failure = "disk full"
        d.pass(1)
        d.recorders[0].finish()
        d.pass(30)
        #expect(d.recorders.count == 1)
        #expect(try d.store.find("latest").incomplete == true)
    }

    @Test func aCallThatSeemsOverEndsOnce() throws {
        let d = try Desk()
        try d.recordCalls(in: "iphone")
        d.calls = ["iphone"]
        d.pass(3)
        #expect(d.recorders[0].source.uncertain)
        d.calls = []
        d.oneSided = ["iphone"]
        d.pass(30)
        #expect(!d.recorders[0].isStopping)
        d.recorders[0].snapshot.oneSided = 1800
        d.pass(1)
        #expect(d.recorders[0].isStopping)
        d.recorders[0].finish()
        d.pass(30)
        #expect(d.recorders.count == 1)
    }

    @Test func aPauseIsAnsweredOnceTheDevicesAreClosed() throws {
        let d = try Desk()
        let id = try d.controller.start().id
        var answered = false
        try d.controller.setPaused(id, true) { answered = true }
        #expect(!answered && d.controller.status.state == .recording)
        d.recorders[0].settle()
        #expect(answered && d.controller.status.state == .paused)
    }

    @Test func aStuckRecorderIsReportedOnce() throws {
        let d = try Desk()
        _ = try d.controller.start()
        d.recorders[0].snapshot.updated = d.time
        d.pass(20)
        #expect(d.controller.status.problems.isEmpty)
        d.pass(5)
        #expect(d.controller.status.problems.count == 1)
    }

    @Test func eachWarningIsToldOnce() throws {
        let d = try Desk()
        _ = try d.controller.start()
        d.recorders[0].snapshot.warnings = ["Is it muted?"]
        d.pass(5)
        #expect(d.told.filter { $0 == "Check the recording" }.count == 1)
    }

    @Test func nothingIsRecordedWithoutPermissionOrSpace() throws {
        let d = try Desk()
        d.mayUseMicrophone = false
        #expect(throws: (any Error).self) { try d.controller.start() }
        d.mayUseMicrophone = nil
        #expect(throws: (any Error).self) { try d.controller.start() }
        d.mayUseMicrophone = true
        d.free = 1000
        #expect(throws: (any Error).self) { try d.controller.start() }
        #expect(d.recorders.isEmpty)
        #expect(try d.store.list().isEmpty)
    }

    @Test func quittingWaitsForAllFiles() throws {
        let d = try Desk()
        let first = try d.controller.start().id
        d.controller.stop(first)
        _ = try d.controller.start()
        var done = false
        d.controller.finishBeforeQuitting { done = true }
        #expect(d.recorders[1].isStopping)
        d.recorders[0].finish()
        #expect(!done)
        d.recorders[1].finish()
        #expect(done)
        #expect(throws: (any Error).self) { try d.controller.start() }
        #expect(d.engines.isEmpty)
    }

    @Test func aCrashKeepsTheRecording() throws {
        let d = try Desk()
        let id = try d.controller.start().id
        try d.restart()
        #expect(try d.store.find(id).state == .interrupted)
        #expect(d.state(id) == .queued)
        d.pass(1)
        #expect(d.engines.first?.request.recording == id)
        #expect(d.engines.first?.request.incomplete == true)
    }

    @Test func remainsOfADeletedRecordingAreRemovedOrReported() throws {
        let d = try Desk()
        let rest = d.store.work.appendingPathComponent("deleted-1")
        try FileManager.default.createDirectory(at: rest, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: rest.appendingPathComponent("mic-01.caf"))
        #expect(chmod(rest.path, 0o500) == 0)
        try d.restart()
        #expect(d.controller.status.problems.contains { $0.contains("could not be removed") })
        #expect(chmod(rest.path, 0o700) == 0)
        try d.restart()
        #expect(d.controller.status.problems.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: d.store.work.path))
    }

    @Test func anOldCopyIsNeverShownAsTheTranscript() async throws {
        let d = try Desk()
        let id = try d.record(), folder = d.store.folder(id).path
        try d.engines[0].succeed()
        try await d.wait("published") { d.state(id) == .done }
        try await d.wait("written at first") { FileManager.default.fileExists(atPath: folder + "/transcript.md") }
        #expect(chmod(folder, 0o500) == 0)
        var copy: Result<URL, any Error>?
        d.controller.jobs.refreshCopy(id) { copy = $0 }
        try await d.wait("refused") { copy != nil }
        #expect(throws: (any Error).self) { try copy?.get() }
        #expect(chmod(folder, 0o700) == 0)
        copy = nil
        d.controller.jobs.refreshCopy(id) { copy = $0 }
        try await d.wait("written") { copy != nil }
        #expect(try copy?.get().lastPathComponent == "transcript.md")

        // The app ended before the copy was written.
        try FileManager.default.removeItem(atPath: folder + "/transcript.md")
        try d.restart()
        try await d.wait("made again") { FileManager.default.fileExists(atPath: folder + "/transcript.md") }
    }
}
