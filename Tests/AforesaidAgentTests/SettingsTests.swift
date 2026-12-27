import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct OldSoundTests {
    private let day = 86400.0

    /// A finished recording with sound and a transcript.
    private func transcribed(_ d: Desk) async throws -> String {
        let id = try d.record()
        for name in ["mic-01.caf", "remote-01.caf", "playback.m4a", "timing.jsonl"] {
            try Data("x".utf8).write(to: d.store.folder(id).appendingPathComponent(name))
        }
        try d.engines.last!.succeed()
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func files(_ d: Desk, _ id: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: d.store.folder(id).path).sorted()
    }

    @Test func soundGoesAfterItsTimeAndTheTranscriptStays() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 29.9 * day
        d.pass(1)
        d.time += 3600
        d.pass(1)
        #expect(try files(d, id).contains("mic-01.caf"))
        d.date += 0.2 * day
        d.time += 3600
        d.pass(1)
        #expect(try files(d, id) == ["recording.json", "timing.jsonl", "transcript.md", "transcripts"])
        #expect(try d.store.find(id).audioDeletedAt != nil)
        #expect(throws: APIError.self) { try d.controller.jobs.add(id) }
        var answer: Result<Playback.Sound, any Error>?
        d.controller.playback.file(id) { answer = $0 }
        #expect(throws: APIError.self) { try answer?.get() }
        #expect(try d.controller.readableTranscript(id).lastPathComponent == "transcript.md")
    }

    @Test func soundWithoutAGoodTranscriptIsKept() async throws {
        let d = try Desk(), damaged = try await transcribed(d)
        try Data("{".utf8).write(to: d.store.folder(damaged).appendingPathComponent("transcripts/1.json"))
        let failed = try await transcribed(d)
        var m = try d.store.find(failed)
        m.transcript?.state = .failed
        try d.store.save(m)
        d.date += 400 * day
        d.time += 3600
        d.pass(1)
        for id in [damaged, failed] { #expect(try files(d, id).contains("mic-01.caf")) }
    }

    @Test func forGoodMeansForGood() async throws {
        let d = try Desk(), id = try await transcribed(d)
        try d.controller.setPreferences(.init(keepAudioDays: 0))
        d.date += 4000 * day
        d.time += 3600
        d.pass(1)
        #expect(try files(d, id).contains("mic-01.caf"))
    }

    @Test func nothingIsDeletedDuringACallAndAnInterruptedDeletionIsFinished() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        d.time += 3600
        let running = try d.controller.start().id
        d.pass(2)
        #expect(try files(d, id).contains("mic-01.caf"))
        d.controller.stop(running)
        d.recorders.last!.finish()
        #expect(chmod(d.store.folder(id).path + "/mic-01.caf", 0o600) == 0)
        var m = try d.store.find(id)
        m.audioDeletedAt = d.date  // as if the app had ended right after noting it
        try d.store.save(m)
        d.pass(1)
        #expect(try !files(d, id).contains("mic-01.caf"))
    }
}

@MainActor @Suite struct PreferencesTests {
    @Test func onlyWhatIsNamedChanges() throws {
        let d = try Desk()
        try d.controller.setPreferences(.init(notifications: false, openAtLogin: true))
        let p = d.controller.preferences
        #expect(p.transcribe && !p.notifications && p.keepAudioDays == 30 && p.openAtLogin && d.opensAtLogin)
        for days in [-1, 3651] { #expect(throws: (any Error).self) { try d.controller.setPreferences(.init(keepAudioDays: days)) } }
        try d.restart()
        #expect(!d.controller.preferences.notifications)
    }

    @Test func oldSettingsKeepSoundForThirtyDays() throws {
        let old = try JSON.decoder.decode(Settings.self, from: Data(#"{"automatic":true,"transcribe":false}"#.utf8))
        #expect(old.keepAudioDays == 30 && !old.transcribe && old.automatic)
    }
}
