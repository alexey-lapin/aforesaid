import AforesaidCore
import Foundation

/// Makes transcripts, one at a time, in a separate program. Recording always goes first: when a call begins, the running
/// transcript is dropped and made again later from the original audio. Main queue only.
final class Jobs {
    private let store: Store
    private let mayRun: () -> Bool
    var onChange: () -> Void = {}
    var notify: (_ title: String, _ body: String) -> Void = { _, _ in }

    private struct Running {
        /// What becomes of the recording instead of a finished transcript. Saved at once, not when the program has ended.
        enum Intent { case finish, again, cancel }
        var process: Process
        var input: Pipe
        var recording: String?  // nil while checking or downloading models
        var job: String
        var output: URL
        var last = EngineMessage()
        var buffer = Data()
        var intent = Intent.finish
        /// Called once nothing touches the recording any more.
        var waiters: [() -> Void] = []
        var lastSign = ProcessInfo.processInfo.systemUptime
        var exit: Int32?
        var outputEnded = false
        var publishing = false
    }
    private var running: Running?
    /// Waiting recordings, oldest first. Kept here so that nothing has to search the disk every second.
    private var queue: [String] = []
    private(set) var downloadProblem: String?
    private var wantsDownload = false
    private var quitting = false
    private let background = DispatchQueue(label: "aforesaid.jobs", qos: .utility)

    init(store: Store, mayRun: @escaping () -> Bool) { self.store = store; self.mayRun = mayRun }

    // MARK: State

    private var engine: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/aforesaid-engine")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    var status: AgentStatus.Work {
        let downloading = wantsDownload || running != nil && running!.recording == nil
        return .init(models: downloading ? .downloading : store.hasModels ? .ready : .missing,
                     recording: running?.recording, progress: running?.last.progress, queued: queue, problem: downloadProblem)
    }

    // MARK: Requests

    /// Picks up what a crash or quitting left behind.
    func recover() throws {
        for m in try store.list().reversed() {
            if m.transcript?.state == .running {
                var m = m
                // The finished file may already be in place, with only the note about it missing.
                if let t = try? store.transcripts(m.id).last.map({ try store.transcript(m.id, $0) }), t.job == m.transcript?.job {
                    m.transcript = .init(state: .done, revision: t.revision)
                    store.writeCopy(t, of: m)
                } else {
                    m.transcript?.state = .queued
                    queue.append(m.id)
                }
                try store.save(m)
            } else if m.transcript?.state == .queued { queue.append(m.id) }
        }
        try? FileManager.default.removeItem(at: store.work)
    }

    /// A recording was saved with its transcript already marked as wanted.
    func queued(_ m: Recording) {
        if m.transcript?.state == .queued, !queue.contains(m.id) { queue.append(m.id) }
        run()
    }

    func add(_ id: String) throws {
        var m = try exact(id)
        guard running?.recording != id else { throw APIError("\(id) is being transcribed right now.") }
        guard m.state != .recording else { throw APIError("\(id) is still being recorded.") }
        m.transcript = .init(state: .queued, revision: m.transcript?.revision)
        try store.save(m)
        queued(m)
        onChange()
    }

    /// `latest` could mean another recording by the time it is carried out.
    private func exact(_ id: String) throws -> Recording {
        let m = try store.find(id)
        guard m.id == id else { throw APIError("This needs an exact recording ID.") }
        return m
    }

    /// `done` is called when nothing touches this recording any more. Cancelling wins over everything else.
    /// A transcript that is already being saved cannot be cancelled, but `deleting` waits for it.
    func cancel(_ id: String, deleting: Bool = false, _ done: @escaping (Result<Void, Error>) -> Void) {
        do {
            let state = try exact(id).transcript?.state
            if let r = running, r.recording == id {
                if r.publishing {
                    guard deleting else { throw APIError("The transcript of \(id) is already being saved.") }
                    running!.intent = .cancel  // no second try if saving fails
                } else {
                    try change(id) { $0.state = .cancelled }
                    stop(.cancel)
                }
                running!.waiters.append { done(.success(())) }
            } else {
                if state == .queued { try change(id) { $0.state = .cancelled } }
                queue.removeAll { $0 == id }
                done(.success(()))
            }
        } catch { done(.failure(error)) }
        onChange()
    }

    /// Also checks and repairs models that are already there.
    func download() throws {
        guard engine != nil else { throw APIError("This build of Aforesaid cannot make transcripts.") }
        downloadProblem = nil
        guard running == nil || running!.recording != nil else { return }
        wantsDownload = true
        run()
        onChange()
    }

    /// Something is about to be recorded. Never waits.
    func makeRoom() { again() }

    func quit() {
        quitting = true
        again()
        try? running?.input.fileHandleForWriting.close()
    }

    /// Drops the running transcript and puts it back in the queue, unless it was already cancelled.
    private func again() {
        guard let r = running, let id = r.recording, r.intent == .finish, !r.publishing else { return }
        try? change(id) { $0.state = .queued }  // if this fails, it still says "running", which the next start puts right
        queue.insert(id, at: 0)
        stop(.again)
    }

    // MARK: Running

    /// Starts the next piece of work if there is any and nothing speaks against it.
    func run() {
        guard running == nil, !quitting, let engine else { return }
        if wantsDownload {
            wantsDownload = false
            return launch(engine, nil, EngineRequest(work: .download, models: store.models), UUID().uuidString, store.work)
        }
        guard mayRun(), !queue.isEmpty, store.hasModels else { return }
        let id = queue.removeFirst(), job = UUID().uuidString, output = store.work.appendingPathComponent(job + ".json")
        do {
            try FileManager.default.createDirectory(at: store.work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try change(id) { $0.state = .running; $0.job = job; $0.problem = nil }
            let m = try store.find(id)
            let request = EngineRequest(work: .transcribe, models: store.models, folder: store.folder(id), output: output, recording: id,
                                        revision: (store.transcripts(id).last ?? 0) + 1, job: job, incomplete: m.incomplete)
            launch(engine, id, request, job, output)
        } catch { try? change(id) { $0.state = .failed; $0.problem = error.localizedDescription } }
    }

    private func launch(_ engine: URL, _ recording: String?, _ request: EngineRequest, _ job: String, _ output: URL) {
        let p = Process(), input = Pipe(), out = Pipe()
        p.executableURL = engine
        p.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        p.currentDirectoryURL = URL(fileURLWithPath: "/")
        p.qualityOfService = .utility
        p.standardInput = input
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        running = Running(process: p, input: input, recording: recording, job: job, output: output)
        out.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            DispatchQueue.main.async { data.isEmpty ? self.outputEnded(job) : self.receive(data, job) }
        }
        p.terminationHandler = { p in DispatchQueue.main.async { self.exited(job, p.terminationStatus) } }
        do {
            try p.run()
            let e = JSONEncoder()
            e.outputFormatting = .withoutEscapingSlashes
            try input.fileHandleForWriting.write(contentsOf: try e.encode(request) + Data("\n".utf8))
        } catch {
            // Without its request it would wait forever.
            running?.last.error = "The transcription program could not be started: \(error.localizedDescription)"
            if p.isRunning { p.terminate() } else { running?.outputEnded = true; exited(job, -1) }
        }
    }

    private func receive(_ data: Data, _ job: String) {
        guard running?.job == job else { return }
        running!.buffer.append(data)
        while let end = running!.buffer.firstIndex(of: 0x0A) {
            let line = running!.buffer[..<end]
            running!.buffer = Data(running!.buffer[(end + 1)...])
            if let m = try? JSONDecoder().decode(EngineMessage.self, from: line) {
                running!.last = m
                running!.lastSign = ProcessInfo.processInfo.systemUptime
            }
        }
    }

    /// Closing its input tells the engine to stop. If it does not, it is killed.
    private func stop(_ intent: Running.Intent) {
        guard let r = running, !r.publishing else { return }
        running!.intent = intent
        try? r.input.fileHandleForWriting.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if r.process.isRunning { kill(r.process.processIdentifier, SIGKILL) } }
    }

    /// Once a second. A program that shows no progress for a long time is stuck, and must not block everything after it.
    func watch() {
        guard let r = running, !r.publishing, r.exit == nil, r.process.isRunning else { return }
        let patience = r.recording == nil ? 1800.0 : 600
        guard ProcessInfo.processInfo.systemUptime - r.lastSign > patience else { return }
        running!.last.error = "The transcription program got stuck."
        kill(r.process.processIdentifier, SIGKILL)
    }

    private func outputEnded(_ job: String) {
        guard running?.job == job else { return }
        running!.outputEnded = true
        finishIfComplete(job)
    }

    private func exited(_ job: String, _ code: Int32) {
        guard running?.job == job else { return }
        running!.exit = code
        finishIfComplete(job)
        // The output normally ends with the program. Do not wait forever if it does not.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in if running?.job == job { outputEnded(job) } }
    }

    private func finishIfComplete(_ job: String) {
        guard let r = running, r.job == job, let code = r.exit, r.outputEnded, !r.publishing else { return }
        let problem = r.last.error ?? (r.last.done == true && code == 0 ? nil : "The transcription program stopped unexpectedly.")
        guard let id = r.recording else {
            downloadProblem = problem
            if problem == nil { notify("Ready to transcribe", "The speech models are installed.") }
            return end()
        }
        guard r.intent == .finish else { return end() }
        if let problem { return failed(id, problem) }
        // Reading and writing the result can take a moment, and a call may begin meanwhile.
        running!.publishing = true
        background.async { [self] in
            let result = Result { try store.publish(r.output, recording: id, job: job) }
            DispatchQueue.main.async { [self] in
                switch result {
                case .success(let t):
                    try? change(id) { $0 = .init(state: .done, revision: t.revision) }
                    notify("Transcript ready", (try? store.find(id))?.title ?? id)
                    end()
                case .failure(let e):
                    if running?.intent == .cancel { try? change(id) { $0.state = .cancelled }; end() } else { failed(id, e.localizedDescription) }
                }
            }
        }
    }

    /// Once more in case it was bad luck, then it is left to the user. An older transcript stays.
    private func failed(_ id: String, _ problem: String) {
        var again = false
        try? change(id) {
            $0.failures = ($0.failures ?? 0) + 1
            again = $0.failures! < 2
            $0.state = again ? .queued : .failed
            $0.problem = problem
        }
        if again { queue.append(id) } else { notify("No transcript", problem) }
        end()
    }

    private func end() {
        guard let r = running else { return }
        running = nil
        try? FileManager.default.removeItem(at: r.output)
        r.waiters.forEach { $0() }
        run()
        onChange()
    }

    private func change(_ id: String, _ work: (inout Recording.Processing) -> Void) throws {
        var m = try store.find(id)
        guard m.transcript != nil else { throw StorageError("\(id) was not meant to be transcribed.") }
        work(&m.transcript!)
        try store.save(m)
    }
}
