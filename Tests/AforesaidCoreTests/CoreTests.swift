import Foundation
import Testing

@testable import AforesaidCore

/// Two apps with a marker ("a" and "b") and one noticed by its audio ("c").
private struct Desk {
    var policy = CallPolicy(apps: [
        CallApp(id: "a", name: "A", programs: [], signal: .marker("x"), grace: 15),
        CallApp(id: "b", name: "B", programs: [], signal: .marker("x"), grace: 15),
        CallApp(id: "c", name: "C", programs: [], signal: .audio, grace: 15)
    ])
    var recording = CallPolicy.Origin.none
    var automatic: Set<String> = ["a", "b", "c"]

    /// Runs one check and carries out the result, like the app does.
    mutating func see(_ at: Double, _ seen: [String: Set<String>?]) -> [CallPolicy.Action] {
        var all: [String: Set<String>?] = ["a": .some([]), "b": .some([]), "c": .some([])]
        for (k, v) in seen { all.updateValue(v, forKey: k) }
        let actions = policy.tick(seen: all, at: at, automatic: automatic, recording: recording)
        for a in actions { if case .start(let app) = a { recording = .call(app: app) } else { recording = .none } }
        return actions
    }
    /// The same for every second of a stretch of time.
    mutating func see(_ seconds: ClosedRange<Int>, _ seen: [String: Set<String>?]) -> [CallPolicy.Action] {
        seconds.flatMap { see(Double($0), seen) }
    }
    mutating func stopByHand() {
        policy.userStopped(recording)
        recording = .none
    }
}

@Suite struct CallPolicyTests {
    @Test func recordsACallAndStopsAfterGrace() {
        var d = Desk()
        #expect(d.see(0, [:]) == [])
        #expect(d.see(1, ["a": ["1"]]) == [.start(app: "a")])
        #expect(d.see(2, ["a": ["1"]]) == [])
        #expect(d.see(3...16, [:]) == [])
        #expect(d.see(17, [:]) == [.stop("the call ended")])
    }
    @Test func nextCallGetsItsOwnRecording() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        #expect(d.see(4, ["a": ["2"]]) == [.stop("another call began"), .start(app: "a")])
    }
    @Test func overlappingCallsAreNotMerged() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        #expect(d.see(60, ["a": ["1", "2"]]) == [])
        #expect(d.see(61, ["a": ["2"]]) == [.stop("another call began"), .start(app: "a")])
    }
    @Test func twoMarkersFromTheStartAreOneCall() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        _ = d.see(2, ["a": ["1", "2"]])
        #expect(d.see(60, ["a": ["2"]]) == [])
    }
    @Test func stoppedByHandStaysStoppedUntilTheNextCall() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        d.stopByHand()
        #expect(d.see(20, ["a": ["1"]]) == [])
        #expect(d.see(21, ["a": ["1", "2"]]) == [])
        #expect(d.see(22, ["a": ["2"]]) == [.start(app: "a")])
    }
    @Test func switchedOffRecordsNothingAndOnCatchesTheRunningCall() {
        var d = Desk()
        d.automatic = []
        #expect(d.see(0, ["a": ["1"]]) == [])
        d.automatic = ["a"]
        #expect(d.see(1, ["a": ["1"]]) == [.start(app: "a")])
        d.automatic = []
        #expect(d.see(2, ["a": ["1"]]) == [])  // the current recording goes on
        #expect(d.recording == .call(app: "a"))
    }
    @Test func aCallThatJustEndedDoesNotStart() {
        var d = Desk()
        d.automatic = []
        _ = d.see(0, ["a": ["1"]])
        d.automatic = ["a"]
        #expect(d.see(1, [:]) == [])
    }
    @Test func manualRecordingIsNotEndedByACall() {
        var d = Desk()
        d.recording = .manual(apps: ["a", "b"])
        #expect(d.see(0, ["a": ["1"]]) == [])
        #expect(d.see(30, [:]) == [])
    }
    @Test func failedCheckNeverStartsOrEndsACall() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        #expect(d.see(60, ["a": nil]) == [])
        #expect(d.see(90, ["a": nil]) == [])
        #expect(d.policy.unseen("a", at: 90) == 90)
        #expect(d.see(91, [:]) == [])
        #expect(d.see(92...106, [:]) == [.stop("the call ended")])
    }
    @Test func oneEmptyLookAfterALongBreakEndsNothing() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        #expect(d.see(600, [:]) == [])
        #expect(d.see(601, ["a": ["1"]]) == [])
    }
    @Test func aShortSecondCallIsNotMissed() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        #expect(d.see(1...4, ["b": ["9"]]) == [.stop("another call began"), .start(app: "b")])
        #expect(d.see(5, ["a": ["2"], "b": ["9"]]) == [])
    }
    @Test func aCallThatSeemedOverIsNoticedAgain() {
        var d = Desk()
        _ = d.see(0...2, ["c": ["audio"]])
        #expect(d.recording == .call(app: "c"))
        d.policy.callIsOver("c")
        d.recording = .none
        #expect(d.see(3...4, [:]) == [])
        #expect(d.see(5...7, ["c": ["audio"]]) == [.start(app: "c")])
    }
    @Test func startingByHandIgnoresAppsThatAreOff() {
        var d = Desk()
        d.automatic = []
        _ = d.see(0, ["a": ["1"], "b": ["1"]])
        #expect(d.policy.claim(at: 0, among: ["b"]) == "b")
        #expect(d.policy.claim(at: 0, among: ["c"]) == nil)
        #expect(d.policy.claim(at: 0, among: []) == nil)
    }
    @Test func occasionalFailuresDoNotKeepACallAlive() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        var stopped: Int?
        for t in 1...60 where stopped == nil {
            let seen: Set<String>? = t % 5 == 0 ? nil : []
            if !d.see(Double(t), ["a": seen]).isEmpty { stopped = t }
        }
        #expect(stopped != nil && stopped! > 15 && stopped! < 30)
    }
    @Test func aCallThatCannotBeCheckedProperlyIsReported() {
        var d = Desk()
        _ = d.see(0, ["a": ["1"]])
        for t in 1...100 { _ = d.see(Double(t), ["a": t % 2 == 0 ? [] : nil]) }
        #expect(d.recording == .none || d.policy.unseen("a", at: 100) > 60)
    }
    @Test func twoFarApartBlipsAreNotACall() {
        var d = Desk()
        #expect(d.see(0, ["c": ["audio"]]) == [])
        #expect(d.see(1, [:]) == [])
        #expect(d.see(2, [:]) == [])
        #expect(d.see(3, ["c": ["audio"]]) == [])
        #expect(d.see(30, ["c": ["audio"]]) == [])
        #expect(d.see(31, ["c": ["audio"]]) == [])
        #expect(d.see(32, ["c": ["audio"]]) == [.start(app: "c")])
    }
    @Test func anotherAppWaitsForItsTurn() {
        var d = Desk()
        _ = d.see(0, ["b": ["1"]])
        #expect(d.see(1, ["a": ["9"], "b": ["1"]]) == [])
        #expect(d.see(2...3, ["a": ["9"], "b": ["1"]]) == [])
        #expect(d.see(4...6, ["a": ["9"]]) == [.stop("another call began"), .start(app: "a")])
    }
    @Test func audioMustLastButOneMissedCheckIsFine() {
        var d = Desk()
        #expect(d.see(0, ["c": ["audio"]]) == [])
        #expect(d.see(1, [:]) == [])
        #expect(d.see(2, ["c": ["audio"]]) == [])
        #expect(d.see(3, ["c": ["audio"]]) == [.start(app: "c")])
        var e = Desk()
        _ = e.see(0, ["c": ["audio"]])
        for t in 1...4 { _ = e.see(Double(t), [:]) }
        #expect(e.see(5, ["c": ["audio"]]) == [])
    }
    @Test func startingByHandTakesTheCallThatIsThere() {
        var d = Desk()
        d.automatic = []
        _ = d.see(0, ["c": ["audio"]])
        #expect(d.policy.claim(at: 0, among: ["a", "c"]) == "c")
        d.recording = .call(app: "c")
        #expect(d.see(1, ["c": ["audio"]]) == [])
        #expect(d.see(2...16, [:]) == [.stop("the call ended")])
        #expect(d.policy.claim(at: 17, among: ["a", "c"]) == nil)
    }
}

@Suite struct TrackClockTests {
    @Test func steadyAudioGivesAnchorsOnly() {
        var c = TrackClock(anchorEvery: 1)
        var events: [TrackClock.Event] = []
        for i in 0..<250 { events += c.add(frames: 480, rate: 48000, at: Double(i) * 0.01) }
        #expect(events.count == 3)
        #expect(!events.contains { if case .gap = $0 { true } else { false } })
    }
    @Test func everyLostBufferIsAGap() {
        var c = TrackClock()
        var gaps = 0
        for at in [0, 0.020, 0.040] {
            for case .gap(let from, let to) in c.add(frames: 480, rate: 48000, at: at) {
                gaps += 1
                #expect(abs(to - from - 0.01) < 0.0001)
            }
        }
        #expect(gaps == 2)
    }
    @Test func smallLossesAddUp() {
        var c = TrackClock()
        var gaps = 0
        for i in 0..<10 { for case .gap in c.add(frames: 480, rate: 48000, at: Double(i) * 0.011) { gaps += 1 } }
        #expect(gaps == 1)
    }
    @Test func aClockThatJumpsBackIsAnchoredAgain() {
        var c = TrackClock()
        _ = c.add(frames: 4800, rate: 48000, at: 0)
        #expect(c.add(frames: 480, rate: 48000, at: 0.05) == [.anchor(frame: 4800, at: 0.05)])
    }
    @Test func reopeningCountsHoweverShort() {
        var c = TrackClock()
        _ = c.add(frames: 480, rate: 48000, at: 0)
        c.newFile()
        #expect(c.add(frames: 240, rate: 24000, at: 0.012) == [.gap(from: 0.01, to: 0.012), .anchor(frame: 0, at: 0.012)])
    }
}

@Suite struct SettingsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func suspendingComesBackAndOffStaysOff() {
        var s = Settings()
        s.apply(AutomaticRequest(on: true))
        let later = now.addingTimeInterval(3600)
        s.apply(AutomaticRequest(on: false, until: later))
        #expect(s.automatic && !s.isActive(at: now) && s.isActive(at: later))
        s.apply(AutomaticRequest(on: false))
        #expect(!s.isActive(at: later))
        s.apply(AutomaticRequest(on: false, until: later))
        #expect(!s.isActive(at: later))  // suspending never turns the switch on
        s.apply(AutomaticRequest(on: true))
        #expect(s.isActive(at: now))
    }
    @Test func nothingIsRecordedByItselfUntilAnAppAndTheSwitchAreOn() throws {
        var s = Settings()
        #expect(!s.automatic && s.apps.allSatisfy { !s.isAutomatic($0) })
        s.apply(AutomaticRequest(on: true))
        #expect(s.automaticApps(at: now).isEmpty)
        s.apply(AutomaticRequest(on: false))
        try s.apply(AppRequest(id: "iphone", automatic: true))
        #expect(s.automaticApps(at: now).isEmpty)
        s.apply(AutomaticRequest(on: true))
        #expect(s.automaticApps(at: now) == ["iphone"])
    }
    @Test func appsCanBeAddedAndRemoved() throws {
        var s = Settings()
        s.apply(AutomaticRequest(on: true))
        try s.apply(AppRequest(id: "us.zoom.xos", automatic: true, name: "Zoom"))
        #expect(s.automaticApps(at: now).contains("us.zoom.xos"))
        #expect(throws: StorageError.self) { try s.apply(AppRequest(id: "us.zoom.xos", automatic: true, name: "Zoom")) }
        #expect(throws: StorageError.self) { try s.apply(AppRequest(id: "nope", automatic: true)) }
        #expect(throws: StorageError.self) { try s.removeApp("iphone") }
        let copy = try JSON.decoder.decode(Settings.self, from: JSON.encoder.encode(s))
        #expect(copy == s)
        try s.removeApp("us.zoom.xos")
        #expect(s.apps.map(\.id) == ["iphone"])
    }
    @Test func anAppWithASurerSignIsAddedLikeAnyOther() throws {
        var s = Settings()
        try s.apply(AppRequest(id: "us.zoom.xos", automatic: true, name: "Zoom"))
        try s.apply(AppRequest(id: "com.microsoft.teams2", automatic: true, name: "Teams"))
        #expect(s.apps.map(\.signal) == [.audio, .audio, .marker("call in progress")])
        #expect(throws: StorageError.self) { try s.apply(AppRequest(id: "com.Microsoft.Teams2", automatic: true, name: "Teams")) }
        try s.removeApp("com.microsoft.teams2")
        try s.apply(AppRequest(id: "com.Microsoft.Teams2", automatic: true, name: "Teams"))
        #expect(s.apps.last?.signal == .marker("call in progress"))
    }
}

@Suite struct StoreTests {
    let store = Store(root: FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-test-\(UUID().uuidString)"))

    @Test func twoRecordingsInOneSecondDoNotCollide() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let now = Date()
        let a = try store.create(title: "Teams call", app: "x", at: now)
        let b = try store.create(title: "Teams call", app: "x", at: now)
        #expect(a.id != b.id)
        #expect(try store.list().count == 2)
    }
    @Test func anIDIsNeverUsedAgain() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let now = Date()
        let a = try store.create(title: "a", app: "x", at: now)
        try FileManager.default.removeItem(at: store.folder(a.id))
        #expect(try store.create(title: "a", app: "x", at: now).id != a.id)
    }
    @Test func onlyTheRightTranscriptIsAcceptedAndRead() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        var m = try store.create(title: "a", app: "x", at: Date())
        let other = try store.create(title: "b", app: "x", at: Date())
        let result = store.root.appendingPathComponent("result.json")
        func write(_ job: String) throws {
            try store.write(
                Transcript(
                    recording: m.id, revision: 1, job: job, models: "x", createdAt: Date(), duration: 1, partial: false, warnings: [],
                    lines: []), to: result)
        }
        m.transcript = .init(state: .queued)
        m.transcript?.job = "j"
        try store.save(m)
        try write("j")
        #expect(throws: StorageError.self) { try store.publish(result, recording: m.id, job: "j") }  // not running
        m.transcript?.state = .running
        try store.save(m)
        try write("old")
        #expect(throws: StorageError.self) { try store.publish(result, recording: m.id, job: "old") }
        try write("j")
        #expect(try store.publish(result, recording: m.id, job: "j").revision == 1)
        try FileManager.default.copyItem(
            at: store.folder(m.id).appendingPathComponent("transcripts"), to: store.folder(other.id).appendingPathComponent("transcripts"))
        #expect(throws: StorageError.self) { try store.transcript(other.id, 1) }
    }
    @Test func latestIsTheLastEvenWithinOneSecond() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try store.create(title: "z", app: "x", at: t)
        let second = try store.create(title: "a", app: "x", at: t.addingTimeInterval(0.5))
        #expect(try store.find("latest").id == second.id)
    }
    @Test func aCrashDoesNotBringADiscardedRecordingBack() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        var m = try store.create(title: "a", app: "x", at: Date())
        m.state = .discarding
        try store.save(m)
        #expect(try store.list().isEmpty)
        #expect(try store.recover(transcribe: true).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.folder(m.id).path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.work.path).isEmpty)
    }
    @Test func aCrashLeavesTheTranscriptQueued() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let m = try store.create(title: "a", app: "x", at: Date())
        _ = try store.recover(transcribe: true)
        let after = try store.find(m.id)
        #expect(after.transcript?.state == .queued && after.incomplete == true)
    }
    @Test func namesCannotLeaveTheFolder() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try store.create(title: "a", app: "x", at: Date())
        for bad in ["..", "../recordings", "", ".", "a/b"] { #expect(throws: StorageError.self) { try store.find(bad) } }
        #expect(throws: StorageError.self) { try store.delete("..") }
    }
    @Test func aRunningRecordingCannotBeDeletedAndACrashIsRecovered() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let m = try store.create(title: "a", app: "x", at: Date())
        #expect(throws: StorageError.self) { try store.delete(m.id) }
        #expect(try store.recover().map(\.id) == [m.id])
        #expect(try store.find("latest").state == .interrupted)
        #expect(throws: StorageError.self) { try store.delete("latest") }
        try store.delete(m.id)
        #expect(try store.list().isEmpty)
    }
    @Test func aCopiedFileCannotPointAtAnotherRecording() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        let live = try store.create(title: "a", app: "x", at: Date())
        let other = try store.create(title: "b", app: "x", at: Date().addingTimeInterval(5))
        var copy = live
        copy.state = .recorded
        try store.write(copy, to: store.folder(other.id).appendingPathComponent("recording.json"))
        #expect(throws: StorageError.self) { try store.delete(other.id) }
        #expect(store.unreadable() == [other.id])
        #expect(try store.find("latest").id == live.id)
    }
    @Test func damagedSettingsAreAnError() throws {
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        #expect(try store.loadSettings() == Settings())  // the very first start
        // Nothing is guessed: that could turn recording on again.
        for text in ["{", "{}", #"{"automatic":true}"#] {
            try Data(text.utf8).write(to: store.settingsFile)
            #expect(throws: StorageError.self) { try store.loadSettings() }
        }
    }
}

@Suite struct HTTPTests {
    func request(_ text: String) -> HTTPRequest? {
        if case .request(let r) = HTTPRequest.parse(Data(text.utf8)) { return r }
        return nil
    }
    @Test func parsesInPieces() {
        let whole = "POST /v1/start HTTP/1.1\r\nHost: 127.0.0.1:5\r\nContent-Length: 2\r\n\r\n{}"
        #expect(HTTPRequest.parse(Data(whole.dropLast().utf8)) == .incomplete)
        #expect(request(whole)?.body == Data("{}".utf8))
    }
    @Test func rejectsBadInput() {
        #expect(HTTPRequest.parse(Data("nonsense\r\n\r\n".utf8)) == .invalid)
        let large = Data("GET / HTTP/1.1\r\nContent-Length: \(HTTPRequest.limit + 1)\r\n\r\n".utf8)
        #expect(HTTPRequest.parse(large) == .invalid && HTTPRequest.parse(large) { $0.path == "/" } == .incomplete)
        for length in [-1, HTTPRequest.largeLimit + 1] {
            #expect(HTTPRequest.parse(Data("GET / HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n".utf8)) == .invalid)
        }
        #expect(HTTPRequest.parse(Data("GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n".utf8)) == .invalid)
        #expect(HTTPRequest.parse(Data(repeating: 65, count: HTTPRequest.limit + 1)) == .invalid)
        #expect(
            HTTPRequest.parse(Data("GET / HTTP/1.1\r\nA: \(String(repeating: "a", count: HTTPRequest.limit))\r\n\r\n".utf8)) == .invalid)
    }
    @Test func onlyLocalPagesWithTheSecretGetIn() {
        func allowed(_ headers: String) -> Bool {
            let r = request("GET / HTTP/1.1\r\n\(headers)\r\n")!
            return r.isLocal(port: 5) && r.bears("s")
        }
        #expect(allowed("Host: 127.0.0.1:5\r\nAuthorization: Bearer s\r\n"))
        #expect(allowed("Host: localhost:5\r\nOrigin: http://localhost:5\r\nAuthorization: Bearer s\r\n"))
        #expect(!allowed("Host: 127.0.0.1:5\r\n"))
        #expect(!allowed("Host: 127.0.0.1:5\r\nAuthorization: Bearer x\r\n"))
        #expect(!allowed("Host: evil.example:5\r\nAuthorization: Bearer s\r\n"))
        #expect(!allowed("Host: 127.0.0.1:5\r\nOrigin: https://evil.example\r\nAuthorization: Bearer s\r\n"))
    }
}

@Suite struct ByteRangeTests {
    @Test func aPlayerCanJump() {
        #expect(ByteRange(nil, size: 10) == .all)
        #expect(ByteRange("bytes=0-", size: 10) == .part(0..<10))
        #expect(ByteRange("bytes=2-4", size: 10) == .part(2..<5))
        #expect(ByteRange("bytes=8-99", size: 10) == .part(8..<10))
        #expect(ByteRange("bytes=-3", size: 10) == .part(7..<10))
        #expect(ByteRange("bytes=-99", size: 10) == .part(0..<10))
    }
    @Test func impossibleAndStrangeRanges() {
        #expect(ByteRange("bytes=10-", size: 10) == .impossible)
        #expect(ByteRange("bytes=-0", size: 10) == .impossible)
        #expect(ByteRange("bytes=0-", size: 0) == .impossible)
        for strange in ["bytes=", "bytes=-", "bytes=5-2", "bytes=1-2,4-5", "bytes=a-b", "bytes=0-x", "bytes=--1", "lines=1-2"] {
            #expect(ByteRange(strange, size: 10) == .all, "\(strange)")
        }
        #expect(ByteRange("bytes=0-9223372036854775807", size: 10) == .part(0..<10))
    }
}

@Suite struct HonestErrorTests {
    private func store() throws -> Store {
        let s = Store(root: FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-errors-\(UUID().uuidString)"))
        try s.prepare()
        return s
    }

    @Test func aDamagedRecordingIsNotCalledMissing() throws {
        let s = try store()
        defer { try? FileManager.default.removeItem(at: s.root) }
        let id = try s.create(title: "A", app: "", at: Date()).id
        try Data("{".utf8).write(to: s.folder(id).appendingPathComponent("recording.json"))
        #expect { try s.find(id) } throws: { $0.localizedDescription.contains("cannot be read") }
        #expect { try s.find("nothing") } throws: { $0.localizedDescription.contains("There is no recording") }
    }

    @Test func anImpossibleTimeIsAFailureAndNotACrash() throws {
        let s = try store()
        defer { try? FileManager.default.removeItem(at: s.root) }
        let log = try LineLog(s.root.appendingPathComponent("timing.jsonl"))
        log.write("anchor", ["at": 1.0])
        #expect(log.failure == nil)
        log.write("anchor", ["at": Double.nan])
        #expect(log.failure != nil)
    }
}
