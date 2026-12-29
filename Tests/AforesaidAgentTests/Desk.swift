import AforesaidCore
import Foundation
import Synchronization
import Testing

@testable import AforesaidAgent

/// The real controller, queue and files, with a Mac that does what the test says.
@MainActor
final class Desk {
    let store = Store(root: FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-test-\(UUID().uuidString)"))
    private(set) var controller: Controller!
    var time = 1000.0
    var date = Date()
    var opensAtLogin = false
    var loginFails = false
    /// Whether the merged sound is like the originals. Used on the queue that compares them, which `gate` can hold up.
    final class Comparing: Sendable {
        let value = Mutex(true)
        let gate = DispatchSemaphore(value: 1)
        let begun = Mutex(0)
        func hold() { gate.wait() }
        func release() { gate.signal() }
    }
    let comparing = Comparing()
    /// Turns "Good morning." into "ru: Good morning.", if the language is there.
    final class Translating: Sendable {
        let languages = Mutex<Set<String>>(["en", "ru"])
        let asked = Mutex<[String]>([])
        let isHeld = Mutex(false), fails = Mutex(false)
        func translate(_ text: String, _ from: String, _ to: String) async throws -> String {
            asked.withLock { $0.append("\(from)>\(to) \(text)") }
            guard languages.withLock({ $0 }).isSuperset(of: [from, to]) else { throw StorageError("Not installed.") }
            if fails.withLock({ $0 }) { throw StorageError("Not today.") }
            while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
            return "\(to): \(text)"
        }
    }
    let translating = Translating()
    private let mixGate = DispatchSemaphore(value: 1)
    /// Apps that are in a call.
    var calls: Set<String> = []
    /// Apps that use only the microphone or only the speakers. This keeps a call going but does not begin one.
    var oneSided: Set<String> = []
    var mayUseMicrophone: Bool? = true
    var free: Int64? = 100_000_000_000
    /// All recorders and engine runs so far, oldest first.
    var recorders: [FakeRecorder] = []
    var engines: [FakeEngine] = []
    var commands: [FakeCommand] = []
    /// Commands from the page that wait for the user.
    var questions: [(command: String, answer: @MainActor (Bool) -> Void)] = []
    var told: [String] = [], toldMore: [String] = []

    init(models: Bool = true, transcribe: Bool = true, live: Bool = false) throws {
        try store.prepare()
        var settings = Settings()
        settings.transcribe = transcribe
        settings.live = live
        try store.write(settings, to: store.settingsFile)
        if models {
            for set in ModelSet.needed { try install(set) }
        }
        try restart()
    }

    /// What the user chooses when asked for a folder with models.
    var modelFolder: URL?
    /// Leaves the window open until the test calls `window`.
    var holdsWindow = false
    var window: ((URL?) -> Void)?

    /// In another folder: a copy of the models from another computer.
    func install(_ set: ModelSet, in models: URL? = nil) throws {
        for file in set.files {
            let url = set.place(file, in: models ?? store.models)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #expect(FileManager.default.createFile(atPath: url.path, contents: Data(file.sha256.utf8)))  // `modelHash` reads it
            #expect(truncate(url.path, off_t(file.bytes)) == 0)  // the right size, but takes no space
        }
    }

    deinit { try? FileManager.default.removeItem(at: store.root) }

    /// Like opening the app again after a crash.
    func restart() throws {
        controller = try Controller(
            store: store,
            mac: Mac(
                clock: { [unowned self] in time },
                date: { [unowned self] in date },
                calls: { [unowned self] apps, inCall in
                    Dictionary(
                        uniqueKeysWithValues: apps.map {
                            ($0.id, calls.contains($0.id) || oneSided.contains($0.id) && inCall($0.id) ? ["call"] : [])
                        })
                },
                mayUseMicrophone: { [unowned self] in mayUseMicrophone },
                microphone: { "Test" },
                freeSpace: { [unowned self] _ in free },
                record: { [unowned self] _, source in
                    recorders.append(FakeRecorder(source))
                    return recorders.last!
                },
                testSound: { $0(true, Check("System audio", true, "")) },
                mix: { [mixGate] _, output in
                    mixGate.wait()
                    mixGate.signal()
                    try Data("sound".utf8).write(to: output)
                },
                compareMerged: { [comparing] _, _ in
                    comparing.begun.withLock { $0 += 1 }
                    comparing.gate.wait()
                    comparing.gate.signal()
                    if !comparing.value.withLock({ $0 }) { throw StorageError("It differs.") }
                },
                opensAtLogin: { [unowned self] in opensAtLogin },
                setOpensAtLogin: { [unowned self] in
                    if loginFails { throw APIError("Refused") }
                    opensAtLogin = $0
                },
                translate: { [translating] text, from, to in try await translating.translate(text, from, to) },
                canTranslate: { [translating] in translating.languages.withLock { $0 }.isSuperset(of: [$0, $1]) },
                summarize: { [unowned self] settings, input, done in
                    let run = FakeCommand(settings, input, done)
                    commands.append(run)
                    return run
                },
                approve: { [unowned self] wish, answer in
                    switch wish {
                    case .command(let text), .modelHost(let text): questions.append((text, answer))
                    }
                },
                chooseModelFolder: { [unowned self] answer in holdsWindow ? (window = answer) : answer(modelFolder) },
                modelHash: { String(decoding: try Data(contentsOf: $0, options: .mappedIfSafe).prefix(64), as: UTF8.self) },
                engine: { [unowned self] request, event in
                    engines.append(FakeEngine(request, event))
                    return engines.last!
                }))
        controller.notify = { [unowned self] title, body, _ in
            told.append(title)
            toldMore.append(body)
        }
    }

    static let teams = "com.microsoft.teams2"
    func addTeams(chosen: Bool = false) throws { try controller.setApp(.init(id: Self.teams, automatic: chosen, name: "Teams")) }
    /// What the user does so that calls in this app are recorded by themselves.
    func recordCalls(in app: String) throws {
        if app == Self.teams, !controller.settings.apps.contains(where: { $0.id == app }) { try addTeams() }
        try controller.setApp(.init(id: app, automatic: true))
        try controller.setAutomatic(.init(on: true))
    }

    /// Holds up the making of sound files until `releaseSound`.
    func holdSound() { mixGate.wait() }
    func releaseSound() { mixGate.signal() }

    func pass(_ seconds: Int) {
        for _ in 0..<seconds {
            time += 1
            controller.tick()
        }
    }

    /// One finished recording. Its transcript has begun if nothing speaks against it.
    @discardableResult
    func record() throws -> String {
        let id = try controller.start().id
        controller.stop(id)
        recorders.last!.finish()
        pass(1)
        return id
    }

    /// The app makes the merged file by itself after a recording, and would replace one that a test puts there before that.
    func waitForSound(_ id: String) async throws {
        try await wait("merged") { FileManager.default.fileExists(atPath: store.folder(id).appendingPathComponent(Store.mergedFile).path) }
    }

    func state(_ id: String) -> Recording.Processing.State? { try? store.find(id).transcript?.state }

    /// Publishing happens on another queue.
    func wait(_ what: Comment, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done(), what)
    }
}

final class FakeRecorder: RecordingRun {
    let source: Recorder.Source
    var snapshot = Recorder.Snapshot(started: true, heardMic: true, heardRemote: true)
    private(set) var pauseWanted = false
    private var pauseDone: (@MainActor @Sendable () -> Void)?
    private var stopped: (@MainActor @Sendable (Recorder.Snapshot) -> Void)?
    init(_ source: Recorder.Source) { self.source = source }
    func setPaused(_ pause: Bool, _ done: @escaping @MainActor @Sendable () -> Void) {
        pauseWanted = pause
        pauseDone = done
    }
    /// The devices have carried out the last wish.
    @MainActor func settle() {
        snapshot.paused = pauseWanted
        pauseDone?()
        pauseDone = nil
    }
    var onStop = {}
    func stop(_ done: @escaping @MainActor @Sendable (Recorder.Snapshot) -> Void) {
        stopped = done
        onStop()
    }
    var isStopping: Bool { stopped != nil }
    /// The files are complete.
    @MainActor func finish() {
        stopped?(snapshot)
        stopped = nil
    }
}

/// A program that writes a summary when the test says so.
@MainActor
final class FakeCommand: CommandRunning {
    let settings: SummarySettings, input: String
    let done: @MainActor (Result<String, any Error>) -> Void
    private(set) var killed = false
    init(_ settings: SummarySettings, _ input: String, _ done: @escaping @MainActor (Result<String, any Error>) -> Void) {
        self.settings = settings
        self.input = input
        self.done = done
    }
    func kill() { killed = true }
}

@MainActor
final class FakeEngine: EngineRun {
    let request: EngineRequest
    private let event: @MainActor (EngineEvent) -> Void
    private(set) var stopped = false
    private(set) var killed = false
    init(_ request: EngineRequest, _ event: @escaping @MainActor (EngineEvent) -> Void) {
        self.request = request
        self.event = event
    }
    var isRunning = true
    func stop() { stopped = true }
    func kill() { killed = true }
    func say(_ m: EngineMessage) { event(.message(m)) }
    func end(_ code: Int32) {
        isRunning = false
        event(.ended(code))
    }

    /// Writes a good result and ends.
    func succeed(words: Bool = true, partial: Bool = false, lines: [Transcript.Line]? = nil, voices: [String: Voices.Voice] = [:]) throws {
        try write(words: words, partial: partial, lines: lines, voices: voices)
        say(.init(done: true))
        end(0)
    }
    func write(words: Bool = true, partial: Bool = false, lines: [Transcript.Line]? = nil, voices: [String: Voices.Voice] = [:]) throws {
        let line = try JSON.decoder.decode(
            Transcript.Line.self, from: Data(#"{"id":1,"track":"mic","speaker":"you","start":0,"end":1,"text":"Hello."}"#.utf8))
        let t = Transcript(
            recording: request.recording!, revision: request.revision!, job: request.job!, models: "test", speech: request.speech,
            createdAt: Date(),
            duration: lines?.map(\.end).max() ?? 1, partial: partial, warnings: [], lines: lines ?? (words ? [line] : []))
        try JSON.encoder.encode(t).write(to: request.output!)
        if !voices.isEmpty {
            let v = Voices(revision: request.revision!, model: "test", voices: voices)
            try JSON.encoder.encode(v).write(to: request.voices!)
        }
    }
}

extension Voices.Voice {
    init(_ vector: [Float], _ start: Double, _ end: Double) { self.init(vector: vector, start: start, end: end) }
}
