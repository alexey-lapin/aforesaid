import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct OldSoundTests {
    private let day = 86400.0

    /// A finished recording with sound and a transcript.
    private func transcribed(_ d: Desk, words: Bool = true, partial: Bool = false) async throws -> String {
        let id = try d.record()
        for name in ["mic-01.caf", "remote-01.caf", "playback.m4a"] {
            try Data("x".utf8).write(to: d.store.folder(id).appendingPathComponent(name))
        }
        let log = ["mic", "remote"].map { #"{"type":"file","track":"\#($0)","file":"\#($0)-01.caf"}"# }.joined(separator: "\n")
        try Data(log.utf8).write(to: d.store.folder(id).appendingPathComponent("timing.jsonl"))
        try d.engines.last!.succeed(words: words, partial: partial)
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func files(_ d: Desk, _ id: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: d.store.folder(id).path).sorted()
    }
    private func hasSound(_ d: Desk, _ id: String) throws -> Bool { try files(d, id).contains("mic-01.caf") }
    /// Hours in which the Mac is awake and the app runs.
    private func hours(_ d: Desk, _ count: Int) {
        for _ in 0..<count {
            d.time += 3600
            d.date += 3600
            d.pass(3)
        }
    }

    @Test func soundGoesAfterItsTimeAndTheTranscriptStays() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 29 * day
        hours(d, 23)
        #expect(try hasSound(d, id))
        hours(d, 24)
        #expect(try hasSound(d, id))
        hours(d, 1)
        #expect(try files(d, id) == ["recording.json", "timing.jsonl", "transcript.md", "transcripts"])
        #expect(try d.store.find(id).audioDeletedAt != nil)
        #expect(throws: APIError.self) { try d.controller.jobs.add(id) }
        var answer: Result<Playback.Sound, any Error>?
        d.controller.playback.file(id) { answer = $0 }
        #expect(throws: APIError.self) { try answer?.get() }
    }

    @Test func aWrongDateDeletesNothing() async throws {
        let d = try Desk(), id = try await transcribed(d)
        for _ in 0..<3 {
            d.date += 4000 * day
            hours(d, 23)
            d.date -= 4000 * day
            hours(d, 1)  // put right, so the count starts again
        }
        #expect(try hasSound(d, id))
        // An end before the start is no age to go by.
        var m = try d.store.find(id)
        m.endedAt = m.startedAt - 100 * day
        #expect(!d.store.soundIsDue(m, days: 30, at: d.date))
    }

    @Test func startingAgainDoesNotCountAsTime() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        for _ in 0..<40 {
            try d.restart()
            d.pass(3)
        }
        #expect(try hasSound(d, id))
        hours(d, 20)
        try d.restart()
        hours(d, 5)  // but the hours before a restart are not lost
        #expect(try !hasSound(d, id))
    }

    @Test func lostSettingsKeepTheSound() async throws {
        let d = try Desk(), id = try await transcribed(d)
        for text in [nil, #"{"automatic":true}"#, #"{"keepAudioDays":-5}"#, #"{"keepAudioDays":null}"#] {
            if let text {
                try Data(text.utf8).write(to: d.store.settingsFile)
            } else {
                try FileManager.default.removeItem(at: d.store.settingsFile)
            }
            try d.restart()
            #expect(d.controller.preferences.keepAudioDays == 0, "\(text ?? "no file")")
        }
        d.date += 400 * day
        hours(d, 30)
        #expect(try hasSound(d, id))
    }

    @Test func soundWithoutAGoodTranscriptIsKept() async throws {
        let d = try Desk(), damaged = try await transcribed(d)
        try Data("{".utf8).write(to: d.store.folder(damaged).appendingPathComponent("transcripts/1.json"))
        let failed = try await transcribed(d), other = try await transcribed(d)
        for (id, change) in [(failed, { (t: inout Recording.Processing) in t.state = .failed }), (other, { $0.revision = 2 })] {
            var m = try d.store.find(id)
            change(&m.transcript!)
            try d.store.save(m)
        }
        let empty = try await transcribed(d, words: false), partial = try await transcribed(d, partial: true)
        d.date += 400 * day
        hours(d, 30)
        for id in [damaged, failed, other, empty, partial] { #expect(try hasSound(d, id)) }
    }

    @Test func filesOfTheUserStay() async throws {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("other.m4a"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("other.m4a/notes.txt"))
        for name in ["my export.caf", "mic-99.caf"] { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("mic-02.caf"), withIntermediateDirectories: true)
        d.date += 31 * day
        hours(d, 25)
        #expect(
            try files(d, id).filter { $0.contains(".caf") || $0.contains(".m4a") } == [
                "mic-02.caf", "mic-99.caf", "my export.caf", "other.m4a"
            ])
        // Sound the user puts back from a backup is theirs.
        try Data("x".utf8).write(to: folder.appendingPathComponent("mic-01.caf"))
        hours(d, 30)
        #expect(try hasSound(d, id))
    }

    @Test func everyChoiceStartsTheTimeAgain() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        hours(d, 23)
        try d.controller.setPreferences(.init(keepAudioDays: 0))
        try d.controller.setPreferences(.init(keepAudioDays: 30))
        hours(d, 23)
        #expect(try hasSound(d, id))
        try d.controller.setPreferences(.init(notifications: false))  // has nothing to do with it
        hours(d, 1)
        #expect(try !hasSound(d, id))
    }

    @Test func settingsLostWhileRunningKeepTheSound() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        hours(d, 23)
        try FileManager.default.removeItem(at: d.store.settingsFile)
        hours(d, 30)
        #expect(try hasSound(d, id))
    }

    @Test func soundInUseWaits() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        hours(d, 20)
        var ready = false
        d.controller.playback.file(id) { _ in ready = true }
        try await d.wait("ready") { ready }
        hours(d, 10)
        #expect(try hasSound(d, id))
        hours(d, 5)
        #expect(try !hasSound(d, id))
    }

    @Test func nothingIsDeletedDuringACallAndAnInterruptedDeletionIsFinished() async throws {
        let d = try Desk(), id = try await transcribed(d), damaged = try await transcribed(d)
        for id in [id, damaged] {
            var m = try d.store.find(id)
            m.audioDeletedAt = d.date
            m.deletingAudio = true  // as if the app had ended right after noting it
            try d.store.save(m)
        }
        try FileManager.default.removeItem(at: d.store.folder(damaged).appendingPathComponent("transcripts/1.json"))
        let running = try d.controller.start().id
        hours(d, 2)
        #expect(try hasSound(d, id))
        d.controller.stop(running)
        d.recorders.last!.finish()
        hours(d, 1)
        #expect(try !hasSound(d, id))
        #expect(try hasSound(d, damaged))  // the transcript is gone, so what is left of the sound is all there is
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

    @Test func aRefusedChangeChangesNothing() throws {
        let d = try Desk()
        d.loginFails = true
        #expect(throws: (any Error).self) { try d.controller.setPreferences(.init(keepAudioDays: 7, openAtLogin: true)) }
        #expect(d.controller.preferences.keepAudioDays == 30)
        var stale = PreferencesRequest(keepAudioDays: 7)
        stale.keepAudioDaysBefore = 90
        #expect(throws: (any Error).self) { try d.controller.setPreferences(stale) }
        stale.keepAudioDaysBefore = 30
        try d.controller.setPreferences(stale)
        #expect(d.controller.preferences.keepAudioDays == 7)
    }

    @Test func oldSettingsWithoutRecordingsGetTheDefault() throws {
        let old = try JSON.decoder.decode(Settings.self, from: Data(#"{"automatic":true,"transcribe":false}"#.utf8))
        #expect(old.keepAudioDays == 30 && !old.transcribe && old.automatic)
    }
}
