import AVFoundation
import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct OldSoundTests {
    private let day = 86400.0

    /// A finished recording with sound and a transcript.
    private func transcribed(_ d: Desk, words: Bool = true, partial: Bool = false) async throws -> String {
        let id = try d.record()
        let folder = d.store.folder(id), format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        var log: [String] = []
        for track in ["mic", "remote"] {
            // Real sound, because originals that cannot be read are never deleted.
            let file = try AVAudioFile(forWriting: folder.appendingPathComponent("\(track)-01.caf"), settings: format.settings)
            let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
            samples.frameLength = 1600
            try file.write(from: samples)
            file.close()
            log.append(#"{"type":"file","track":"\#(track)","file":"\#(track)-01.caf"}"#)
            log.append(#"{"type":"anchor","file":"\#(track)-01.caf","frame":0,"at":0}"#)
        }
        log.append(#"{"type":"end","at":0.1}"#)
        try Data("x".utf8).write(to: folder.appendingPathComponent("merged.m4a"))
        try Data(log.joined(separator: "\n").utf8).write(to: folder.appendingPathComponent("timing.jsonl"))
        try d.engines.last!.succeed(words: words, partial: partial)
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func files(_ d: Desk, _ id: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: d.store.folder(id).path).sorted()
    }
    private func contents(_ folder: URL) throws -> [String: Data] {
        try Dictionary(
            uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: folder.path).filter {
                $0.contains("0") || $0.contains("merged")
            }
            .map { ($0, try Data(contentsOf: folder.appendingPathComponent($0))) })
    }
    private func hasSound(_ d: Desk, _ id: String) throws -> Bool { try files(d, id).contains("mic-01.caf") }
    /// Hours in which the Mac is awake and the app runs.
    private func hours(_ d: Desk, _ count: Int) async throws {
        for _ in 0..<count {
            d.time += 3600
            d.date += 3600
            // The merged file is compared on another queue before the originals go.
            for _ in 0..<5 {
                d.pass(1)
                try await d.wait("compared") { !d.controller.oldSound.isComparing }
            }
        }
    }

    @Test func theOriginalsGoFirstAndTheMergedSoundLater() async throws {
        let d = try Desk(), id = try await transcribed(d), text = ["recording.json", "timing.jsonl", "transcript.md", "transcripts"]
        d.date += 6 * day
        try await hours(d, 24 + 23)
        #expect(try hasSound(d, id))
        try await hours(d, 1)
        #expect(try files(d, id) == ["merged.m4a"] + text)
        let m = try d.store.find(id)
        #expect(m.originalsDeletedAt != nil && m.audioDeletedAt == nil)
        #expect(throws: APIError.self) { try d.controller.jobs.add(id) }
        var answer: Result<Playback.Sound, any Error>?
        d.controller.playback.file(id, ahead: true) { answer = $0 }
        try await d.wait("still to be heard") { answer != nil }
        #expect(try answer?.get().problems == [])

        d.date += 21 * day
        try await hours(d, 24 + 23)
        #expect(try files(d, id) == ["merged.m4a"] + text)
        try await hours(d, 24)
        #expect(try files(d, id) == text)
        #expect(try d.store.find(id).audioDeletedAt != nil)
        answer = nil
        d.controller.playback.file(id) { answer = $0 }
        #expect(throws: APIError.self) { try answer?.get() }
    }

    @Test func theOriginalsStayUntilTheMergedSoundIsWhole() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.comparing.value.withLock { $0 = false }
        d.date += 8 * day
        try await hours(d, 30)
        #expect(try hasSound(d, id) && d.store.find(id).originalsGone == nil)
        // Made again if it is missing.
        d.comparing.value.withLock { $0 = true }
        try FileManager.default.removeItem(at: d.store.folder(id).appendingPathComponent("merged.m4a"))
        try await hours(d, 1)
        #expect(try !hasSound(d, id) && files(d, id).contains("merged.m4a"))
        // Without the originals it cannot be made again, and nobody pretends that it can.
        try FileManager.default.removeItem(at: d.store.folder(id).appendingPathComponent("merged.m4a"))
        var answer: Result<Playback.Sound, any Error>?
        d.controller.playback.file(id) { answer = $0 }
        try await d.wait("answered") { answer != nil }
        #expect(throws: APIError.self) { try answer?.get() }
    }

    @Test func originalsThatCannotBeReadStay() async throws {
        let d = try Desk(), id = try await transcribed(d)
        try Data("damaged".utf8).write(to: d.store.folder(id).appendingPathComponent("remote-01.caf"))
        d.date += 20 * day
        try await hours(d, 30)
        #expect(try hasSound(d, id))
    }

    @Test func whatIsKeptByHandStaysUntilThatIsTakenBack() async throws {
        let d = try Desk(), both = try await transcribed(d), merged = try await transcribed(d)
        _ = try d.controller.change(both, .init(keepOriginals: true))
        _ = try d.controller.change(merged, .init(keepMerged: true))
        d.date += 400 * day
        try await hours(d, 30)
        #expect(try hasSound(d, both) && files(d, both).contains("merged.m4a"))  // never without the merged file
        #expect(try !hasSound(d, merged) && files(d, merged).contains("merged.m4a"))
        _ = try d.controller.change(both, .init(keepOriginals: false))
        _ = try d.controller.change(merged, .init(keepMerged: false))
        try await hours(d, 23)
        // On and off again within the hour: the time for changing one's mind begins again.
        _ = try d.controller.change(both, .init(keepMerged: true))
        _ = try d.controller.change(both, .init(keepMerged: false))
        try await hours(d, 2)
        #expect(try hasSound(d, both) && !files(d, merged).contains("merged.m4a"))
        try await hours(d, 24)
        #expect(try !files(d, both).contains { $0.hasSuffix(".caf") || $0.hasSuffix(".m4a") })
    }

    /// Comparing takes a while, and anything can happen meanwhile.
    @Test(arguments: ["keep", "period", "date", "look", "file", "nothing"]) func whatChangesDuringTheComparisonCounts(_ what: String)
        async throws
    {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 8 * day
        try await hours(d, 23)
        d.comparing.hold()
        d.time += 3600
        d.date += 3600
        d.pass(2)
        try await d.wait("comparing") { d.comparing.begun.withLock { $0 } == 1 }
        #expect(d.controller.oldSound.isComparing)
        switch what {
        case "keep":
            _ = try d.controller.change(id, .init(keepOriginals: true))
            _ = try d.controller.change(id, .init(keepOriginals: false))
        case "period": try d.controller.setPreferences(.init(keeping: .init(originals: 6, merged: 30)))
        case "date": d.date += 60 * day  // now even the merged file seems old enough
        case "look":
            d.time += 3600
            d.pass(1)
        case "file": try Data("another".utf8).write(to: d.store.folder(id).appendingPathComponent("merged.m4a"))
        default: break
        }
        d.comparing.release()
        try await d.wait("compared") { !d.controller.oldSound.isComparing }
        d.pass(1)
        #expect(try hasSound(d, id) == (what != "nothing") && files(d, id).contains("merged.m4a"), "\(what)")
    }

    /// The last look found the originals due. Then the date jumps, before anything was deleted.
    @Test func everyKindOfSoundNeedsItsOwnLooks() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 8 * day
        try await hours(d, 23)
        d.time += 3600
        d.pass(1)
        d.date += 60 * day
        d.pass(5)
        #expect(try hasSound(d, id) && files(d, id).contains("merged.m4a"))
        try await hours(d, 22)
        #expect(try hasSound(d, id))
        try await hours(d, 2)
        #expect(try !files(d, id).contains("merged.m4a"))
    }

    /// As if the app had ended after each step of a deletion. Also when the settings were lost with it, nothing may be missing afterwards.
    @Test(arguments: [SoundKind.originals, .all], [0, 1, 2, 3]) func anUnfinishedDeletionIsUndoneAtTheStart(_ kind: SoundKind, _ moved: Int)
        async throws
    {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id), before = try contents(folder)
        let bin = folder.appendingPathComponent(".deleting-\(kind.rawValue)")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["mic-01.caf", "remote-01.caf", "merged.m4a"].prefix(kind == .all ? moved : min(moved, 2)) {
            try FileManager.default.moveItem(at: folder.appendingPathComponent(name), to: bin.appendingPathComponent(name))
        }
        try FileManager.default.removeItem(at: d.store.settingsFile)
        try d.restart()
        #expect(try contents(folder) == before && !d.store.hasUnfinishedDeletion(id))
        #expect(try d.store.find(id).originalsGone == nil && d.controller.preferences.keeping == .forGood)
    }

    @Test func aFinishedDeletionIsCleanedUpAtTheStart() async throws {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id)
        let bin = folder.appendingPathComponent(".deleting-originals")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("mic-01.caf"), to: bin.appendingPathComponent("mic-01.caf"))
        var m = try d.store.find(id)
        m.originalsDeletedAt = d.date
        try d.store.save(m)
        try d.restart()
        #expect(try !hasSound(d, id) && !d.store.hasUnfinishedDeletion(id) && files(d, id).contains("merged.m4a"))
    }

    @Test func aNewFileWithTheSameNameStaysToo() async throws {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id), bin = folder.appendingPathComponent(".deleting-all")
        let original = try Data(contentsOf: folder.appendingPathComponent("mic-01.caf"))
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("mic-01.caf"), to: bin.appendingPathComponent("mic-01.caf"))
        try Data("new".utf8).write(to: folder.appendingPathComponent("mic-01.caf"))
        try d.store.settleDeletion(id)
        #expect(try Data(contentsOf: folder.appendingPathComponent("saved-mic-01.caf")) == original)
        #expect(try Data(contentsOf: folder.appendingPathComponent("mic-01.caf")) == Data("new".utf8))
    }

    /// Overwritten in place with as many bytes, and with its old date put back.
    @Test func aHiddenChangeStartsTheCountAgain() async throws {
        let d = try Desk(), id = try await transcribed(d), file = d.store.folder(id).appendingPathComponent("mic-01.caf")
        d.date += 31 * day
        try await hours(d, 23)
        var before = stat()
        #expect(stat(file.path, &before) == 0)
        let handle = try FileHandle(forUpdating: file)
        try handle.seek(toOffset: before.st_size > 4 ? UInt64(before.st_size - 4) : 0)
        try handle.write(contentsOf: Data("abcd".utf8))
        try handle.close()
        #expect(utimensat(AT_FDCWD, file.path, [before.st_atimespec, before.st_mtimespec], 0) == 0)
        try await hours(d, 23)
        #expect(try hasSound(d, id))
        try await hours(d, 1)
        #expect(try !hasSound(d, id))
    }

    /// The date is already past both periods. Before the deletion, or before the last look, something else lies there.
    @Test(arguments: [22, 24]) func otherFilesNeedTheirOwnLooks(_ looks: Int) async throws {
        let d = try Desk(), id = try await transcribed(d), merged = d.store.folder(id).appendingPathComponent("merged.m4a")
        d.date += 31 * day
        try await hours(d, min(looks, 23))
        if looks == 24 {
            d.time += 3600
            d.pass(1)  // only the look
        }
        try Data("another".utf8).write(to: merged)
        try await hours(d, 23)
        #expect(try hasSound(d, id) && Data(contentsOf: merged) == Data("another".utf8))
        try await hours(d, 1)
        #expect(try !hasSound(d, id))
    }

    /// Someone copied the originals back from a backup.
    @Test func originalsThatWerePutBackStay() async throws {
        let d = try Desk(), id = try await transcribed(d), original = d.store.folder(id).appendingPathComponent("remote-01.caf")
        let sound = try Data(contentsOf: original)
        d.date += 8 * day
        try await hours(d, 26)
        #expect(try !hasSound(d, id))
        try sound.write(to: original)
        d.date += 30 * day
        try await hours(d, 26)
        #expect(try !files(d, id).contains("merged.m4a") && Data(contentsOf: original) == sound)
    }

    @Test func aFailedDeletionChangesNothing() async throws {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id), before = try contents(folder),
            m = try d.store.find(id)
        let expected = try d.store.fingerprint(m, .all)
        // macOS refuses to move a locked file, so this fails in the middle.
        for name in ["mic-01.caf", "remote-01.caf", "merged.m4a"] {
            let file = folder.appendingPathComponent(name)
            #expect(chflags(file.path, UInt32(UF_IMMUTABLE)) == 0)
            #expect(throws: (any Error).self) { try d.store.deleteSound(id, .all, expected, at: d.date) }
            #expect(chflags(file.path, 0) == 0)
            #expect(try contents(folder) == before && d.store.find(id) == m, "\(name)")
        }
    }

    @Test func anotherSettingDoesNotBringBackALostPeriod() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        try await hours(d, 23)
        try FileManager.default.removeItem(at: d.store.settingsFile)
        try d.controller.setPreferences(.init(notifications: false))
        #expect(d.controller.preferences.keeping == .forGood)
        try await hours(d, 30)
        #expect(try hasSound(d, id))
    }

    /// Files from before the merged file had two sides.
    @Test func theOldMergedFileStaysUntilTheNewOneWasCompared() async throws {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("merged.m4a"), to: folder.appendingPathComponent("playback.m4a"))
        try Data("damaged".utf8).write(to: folder.appendingPathComponent("remote-01.caf"))
        var answer: Result<Playback.Sound, any Error>?
        d.controller.playback.file(id, ahead: true) { answer = $0 }
        try await d.wait("answered") { answer != nil }
        #expect(try answer?.get().url.lastPathComponent == "playback.m4a")  // it still has both voices
        d.date += 8 * day
        try await hours(d, 26)
        #expect(try files(d, id).contains("playback.m4a") && hasSound(d, id))
    }

    @Test func aWrongDateDeletesNothing() async throws {
        let d = try Desk(), id = try await transcribed(d)
        for _ in 0..<3 {
            d.date += 4000 * day
            try await hours(d, 23)
            d.date -= 4000 * day
            try await hours(d, 1)  // put right, so the count starts again
        }
        #expect(try hasSound(d, id))
        // An end before the start is no age to go by.
        var m = try d.store.find(id)
        m.endedAt = m.startedAt - 100 * day
        #expect(d.store.dueSound(m, .init(originals: 7, merged: 30), at: d.date) == nil)
    }

    @Test func startingAgainDoesNotCountAsTime() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        for _ in 0..<40 {
            try d.restart()
            d.pass(3)
        }
        #expect(try hasSound(d, id))
        try await hours(d, 20)
        try d.restart()
        try await hours(d, 5)  // but the hours before a restart are not lost
        #expect(try !hasSound(d, id))
    }

    @Test func lostSettingsKeepTheSound() async throws {
        let d = try Desk(), id = try await transcribed(d)
        for text in [
            nil, #"{"automatic":true}"#, #"{"keepAudioDays":-5}"#, #"{"keepAudioDays":null}"#, #"{"keeping":null}"#,
            #"{"keeping":{"originals":1,"merged":-1}}"#
        ] {
            if let text {
                try Data(text.utf8).write(to: d.store.settingsFile)
            } else {
                try FileManager.default.removeItem(at: d.store.settingsFile)
            }
            try d.restart()
            #expect(d.controller.preferences.keeping == .forGood, "\(text ?? "no file")")
        }
        d.date += 400 * day
        try await hours(d, 30)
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
        try await hours(d, 30)
        for id in [damaged, failed, other, empty, partial] { #expect(try hasSound(d, id)) }
    }

    @Test func filesOfTheUserStay() async throws {
        let d = try Desk(), id = try await transcribed(d), folder = d.store.folder(id)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("other.m4a"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("other.m4a/notes.txt"))
        for name in ["my export.caf", "mic-99.caf"] { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("mic-02.caf"), withIntermediateDirectories: true)
        d.date += 31 * day
        try await hours(d, 25)
        #expect(
            try files(d, id).filter { $0.contains(".caf") || $0.contains(".m4a") } == [
                "mic-02.caf", "mic-99.caf", "my export.caf", "other.m4a"
            ])
        // Sound the user puts back from a backup is theirs.
        try Data("x".utf8).write(to: folder.appendingPathComponent("mic-01.caf"))
        try await hours(d, 30)
        #expect(try hasSound(d, id))
    }

    @Test func everyChoiceStartsTheTimeAgain() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        try await hours(d, 23)
        try d.controller.setPreferences(.init(keeping: .forGood))
        try d.controller.setPreferences(.init(keeping: .init(originals: 7, merged: 30)))
        try await hours(d, 23)
        #expect(try hasSound(d, id))
        try d.controller.setPreferences(.init(notifications: false))  // has nothing to do with it
        try await hours(d, 1)
        #expect(try !hasSound(d, id))
    }

    @Test func settingsLostWhileRunningKeepTheSound() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        try await hours(d, 23)
        try FileManager.default.removeItem(at: d.store.settingsFile)
        try await hours(d, 30)
        #expect(try hasSound(d, id))
    }

    @Test func soundInUseWaits() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        try await hours(d, 20)
        var ready = false
        d.controller.playback.file(id) { _ in ready = true }
        try await d.wait("ready") { ready }
        try await hours(d, 10)
        #expect(try hasSound(d, id))
        try await hours(d, 5)
        #expect(try !hasSound(d, id))
    }

    @Test func nothingIsDeletedDuringACall() async throws {
        let d = try Desk(), id = try await transcribed(d)
        d.date += 31 * day
        try await hours(d, 23)
        let running = try d.controller.start().id
        try await hours(d, 5)
        #expect(try hasSound(d, id))
        d.controller.stop(running)
        d.recorders.last!.finish()
        try await hours(d, 1)
        #expect(try !hasSound(d, id))
    }
}

@MainActor @Suite struct PreferencesTests {
    @Test func onlyWhatIsNamedChanges() throws {
        let d = try Desk()
        try d.controller.setPreferences(.init(notifications: false, openAtLogin: true))
        let p = d.controller.preferences
        #expect(p.transcribe && !p.notifications && p.keeping == Keeping(originals: 7, merged: 30) && p.openAtLogin && d.opensAtLogin)
        for days in [-1, 3651] {
            #expect(throws: (any Error).self) { try d.controller.setPreferences(.init(keeping: .init(originals: 1, merged: days))) }
        }
        try d.restart()
        #expect(!d.controller.preferences.notifications)
    }

    @Test func aRefusedChangeChangesNothing() throws {
        let d = try Desk()
        d.loginFails = true
        #expect(throws: (any Error).self) {
            try d.controller.setPreferences(.init(keeping: .init(originals: 1, merged: 7), openAtLogin: true))
        }
        #expect(d.controller.preferences.keeping.merged == 30)
        var stale = PreferencesRequest(keeping: .init(originals: 1, merged: 7))
        stale.keepingBefore = .init(originals: 7, merged: 90)
        #expect(throws: (any Error).self) { try d.controller.setPreferences(stale) }
        stale.keepingBefore = .init(originals: 7, merged: 30)
        try d.controller.setPreferences(stale)
        #expect(d.controller.preferences.keeping.merged == 7)
    }

    @Test func oldSettingsWithoutRecordingsGetTheDefault() throws {
        let old = try JSON.decoder.decode(Settings.self, from: Data(#"{"automatic":true,"transcribe":false}"#.utf8))
        #expect(old.keeping == Keeping(originals: 7, merged: 30) && !old.transcribe && old.automatic)
    }

    /// There was one period for all sound.
    @Test func theOldPeriodBecomesTheOneForTheMergedSound() throws {
        for (days, keeping) in [(30, Keeping(originals: 7, merged: 30)), (3, .init(originals: 3, merged: 3)), (0, .forGood)] {
            #expect(try JSON.decoder.decode(Settings.self, from: Data(#"{"keepAudioDays":\#(days)}"#.utf8)).keeping == keeping)
        }
        let old =
            #"{"version":1,"id":"a","title":"A","app":"a","startedAt":"2026-01-01T00:00:00Z","endedAt":"2026-01-01T01:00:00Z","timeZone":"UTC","state":"recorded","startedBy":"x","heardMic":true,"heardRemote":true,"warnings":[],"audioDeletedAt":"2026-02-01T00:00:00Z"}"#
        let m = try JSON.decoder.decode(Recording.self, from: Data(old.utf8))
        #expect(m.originalsGone == m.audioDeletedAt && m.originalsGone != nil)
    }
}

@MainActor @Suite struct RecordingChangeTests {
    @Test func aTitleChangesDuringAndAfterTheRecording() async throws {
        let d = try Desk(), id = try d.controller.start().id
        #expect(try d.controller.change(id, .init(title: "  Weekly\n plan ")).title == "Weekly plan")
        #expect(d.controller.status.recording?.title == "Weekly plan")
        d.controller.stop(id)
        #expect(throws: APIError.self) { try d.controller.change(id, .init(title: "Lost")) }  // the last note is being written
        d.recorders.last!.finish()
        d.pass(1)
        try d.engines.last!.succeed()
        try await d.wait("published") { d.state(id) == .done }
        #expect(try d.store.find(id).title == "Weekly plan")
        _ = try d.controller.change(id, .init(title: "Plan for May"))
        try await d.wait("the copy has the new title") {
            (try? String(contentsOf: d.store.folder(id).appendingPathComponent("transcript.md"), encoding: .utf8))?.contains("Plan for May")
                == true
        }
        for bad in [" ", String(repeating: "x", count: 201)] {
            #expect(throws: (any Error).self) { try d.controller.change(id, .init(title: bad)) }
        }
        #expect(throws: (any Error).self) { try d.controller.change("latest", .init(title: "x")) }
        #expect(try d.store.find(id).title == "Plan for May")
    }

    @Test func theFilesOfARecordingAreNamedAndDated() async throws {
        let d = try Desk(), id = try d.record(), folder = d.store.folder(id)
        for name in ["mic-01.caf", "merged.m4a", "notes.txt"] { try Data("xx".utf8).write(to: folder.appendingPathComponent(name)) }
        try Data(#"{"type":"file","track":"mic","file":"mic-01.caf"}"#.utf8).write(to: folder.appendingPathComponent("timing.jsonl"))
        let keeping = Keeping(originals: 7, merged: 3), end = try d.store.find(id).endedAt!
        var f = try d.store.files(id, keeping, at: d.date)
        #expect(
            f.files.filter { $0.kind != .text }.map { "\($0.kind) \($0.name) \($0.bytes)" } == [
                "merged merged.m4a 2", "original mic-01.caf 2", "other notes.txt 2"
            ])
        #expect(f.originals.state == .needsTranscript && f.merged.state == .needsTranscript)
        try d.engines.last!.succeed()
        try await d.wait("published") { d.state(id) == .done }
        f = try d.store.files(id, keeping, at: d.date)
        #expect(f.originals == .init(.until, end + 7 * 86400) && f.merged == f.originals)  // never before the originals
        #expect(try d.store.files(id, keeping, at: end + 8 * 86400).originals.state == .due)
        _ = try d.controller.change(id, .init(keepOriginals: true))
        f = try d.store.files(id, keeping, at: d.date)
        #expect(f.originals.state == .kept && f.merged.state == .withOriginals)
    }
}
