import AforesaidCore
import Foundation

/// Makes transcripts, one at a time, in a separate program. Recording always goes first: when a call begins, the running
/// transcript is dropped and made again later from the original audio.
@MainActor
final class Jobs {
    private let store: Store
    private let mayRun: () -> Bool
    var onChange: () -> Void = {}
    var notify: (_ title: String, _ body: String) -> Void = { _, _ in }

    private struct Running {
        /// What becomes of the recording instead of a finished transcript. Saved at once, not when the program has ended.
        enum Intent { case finish, again, cancel }
        var run: (any EngineRun)?
        var recording: String?  // nil while checking or downloading models
        var sets: [String] = []
        var job: String
        /// Where models come from.
        var source: Source?
        /// The unfinished transcript. A download has none.
        var output: URL?
        /// How the speakers sound. May be missing.
        var voices: URL? { output.map(Self.voices) }
        static func voices(_ output: URL) -> URL { output.appendingPathExtension("voices") }
        var last = EngineMessage()
        var intent = Intent.finish
        /// The transcript is complete, and the program is only doing extras.
        var isWritten = false
        /// Called once nothing touches the recording any more.
        var waiters: [() -> Void] = []
        var lastSign: Double
        var publishing = false
    }
    private var running: Running?
    /// Waiting recordings, oldest first. Kept here so that nothing has to search the disk every second.
    private var queue: [String] = []
    /// Why the last download failed, by model set.
    private var problems: [String: String] = [:]
    var onTranscript: (_ recording: String) -> Void = { _ in }
    /// The model sets to check or download next.
    private var wanted: Set<String> = []
    /// Where they come from, as it was when they were asked for.
    private var sources: [String: Source] = [:]
    private struct Source: Equatable {
        /// To copy them from. Without one, they are downloaded.
        var folder: URL?
        /// Nil is the standard one.
        var host: String?
    }
    var choice: () -> SpeechChoice = { .automatic }
    var modelHost: () -> String? = { nil }
    var liveLines: (_ recording: String) -> [Transcript.Line] = { _ in [] }
    private var quitting = false
    let background = DispatchQueue(label: "aforesaid.jobs", qos: .utility)

    private let launchEngine: EngineLaunch?
    private let clock: () -> Double

    init(store: Store, engine: EngineLaunch?, clock: @escaping () -> Double, mayRun: @escaping () -> Bool) {
        self.store = store
        launchEngine = engine
        self.clock = clock
        self.mayRun = mayRun
    }

    // MARK: State

    var status: AgentStatus.Work {
        let downloading = running?.sets ?? []
        func isStandard(in sets: some Sequence<String>) -> Bool { ModelSet.standard.contains { sets.contains($0.id) } }
        return .init(
            // An optional one keeps nothing waiting that works without it.
            models: isStandard(in: downloading) ? .downloading : isStandard(in: wanted) ? .waiting : store.hasModels ? .ready : .missing,
            downloading: downloading, toDownload: wanted.sorted(), downloadProblems: problems,
            hasParakeet: ModelSet.parakeet.isInstalled(in: store.models),
            recording: running?.recording, progress: running?.last.progress, queued: queue,
            problem: problems.isEmpty ? nil : Set(problems.values).sorted().joined(separator: " "))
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
                } else {
                    m.transcript?.state = .queued
                    queue.append(m.id)
                }
                try store.save(m)
            } else if m.transcript?.state == .queued {
                queue.append(m.id)
            }
        }
        for m in try store.list() where store.hasOldCopy(m) { refreshCopy(m.id) }
        // Also holds what is left of recordings whose deletion was interrupted.
        if FileManager.default.fileExists(atPath: store.work.path) {
            attempt(Log.transcripts, "Emptying the work folder") { try FileManager.default.removeItem(at: store.work) }
        }
    }

    /// A recording was saved with its transcript already marked as wanted.
    func queued(_ m: Recording) {
        if m.transcript?.state == .queued, !queue.contains(m.id) { queue.append(m.id) }
        run()
    }

    /// Without a choice, one that failed is tried again as it was.
    func add(_ id: String, _ choice: SpeechChoice? = nil) throws {
        var m = try exact(id)
        guard running?.recording != id else { throw APIError("\(id) is being transcribed right now.") }
        guard m.state != .recording else { throw APIError("\(id) is still being recorded.") }
        guard m.originalsDeletedAt == nil else {
            throw APIError("The original sound of \(id) was deleted, so no new transcript can be made.")
        }
        let failed = choice == nil && m.transcript?.state == .failed ? m.transcript : nil
        let choice = choice ?? failed?.choice
        if (failed?.speech?.others ?? choice?.model) == .parakeet { try checkParakeet() }
        m.transcript = .init(state: .queued, revision: m.transcript?.revision, choice: choice)
        m.transcript!.speech = failed?.speech
        try store.save(m)
        queued(m)
        onChange()
    }

    private func checkParakeet() throws {
        guard ModelSet.parakeet.isInstalled(in: store.models) else {
            throw APIError("\(ModelSet.parakeet.name) is not installed. Download it in Settings, or choose another model.")
        }
    }

    /// Decided as late as possible, because the live text may only just have been finished. What was decided stays.
    private func decide(_ m: Recording) throws -> SpeechDecision {
        let speech =
            m.transcript?.speech
            ?? (m.transcript?.choice ?? choice())
            .decide(live: liveLines(m.id), isParakeetInstalled: ModelSet.parakeet.isInstalled(in: store.models))
        if speech.others == .parakeet { try checkParakeet() }
        return speech
    }

    /// Whether something waits for this optional model or uses it right now.
    func needs(_ set: ModelSet) -> Bool {
        if wanted.contains(set.id) || running?.sets.contains(set.id) == true { return true }
        return (queue + [running?.recording].compactMap(\.self)).contains {
            let t = (try? store.find($0))?.transcript
            return t?.choice?.model?.files.id == set.id || t?.speech?.others.files.id == set.id
        }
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
                done(.success(()))
            }
            queue.removeAll { $0 == id }  // also one that was put back for a call and whose program is still ending
        } catch { done(.failure(error)) }
        onChange()
    }

    /// Also checks and repairs models that are already there.
    func download(_ sets: [String], from folder: URL? = nil) throws {
        guard launchEngine != nil else { throw APIError("This build of Aforesaid cannot make transcripts.") }
        let source = Source(folder: folder, host: folder == nil ? modelHost() : nil)
        if let running, running.source != source, let id = sets.first(where: running.sets.contains) {
            let name = ModelSet.all.first { $0.id == id }?.name ?? id
            throw APIError("\(name) is already being fetched from somewhere else. Try again when that is done.")
        }
        for id in sets {
            problems[id] = nil
            sources[id] = source
        }
        wanted.formUnion(Set(sets).subtracting(running?.sets ?? []))
        run()
        onChange()
    }

    /// Models that were in a folder, but not complete. Says so where a failed download would.
    func leftOut(_ reasons: [String: String]) {
        for (id, reason) in reasons where !wanted.contains(id) && running?.sets.contains(id) != true { problems[id] = reason }
        onChange()
    }

    /// The model was removed, so nobody needs to know why it could not be downloaded.
    func forgetProblem(_ set: String) { problems[set] = nil }

    /// Something is about to be recorded. Never waits.
    func makeRoom() { again() }

    func quit() {
        quitting = true
        again()
        if running?.recording == nil { running?.run?.stop() }
    }

    /// Drops the running transcript and puts it back in the queue, unless it was already cancelled.
    private func again() {
        guard let r = running, let id = r.recording, r.intent == .finish, !r.publishing else { return }
        // Then nothing has to be done again.
        if r.isWritten { return r.run?.stop() ?? () }
        note(id) { $0.state = .queued }  // if this fails, it still says "running", which the next start puts right
        queue.insert(id, at: 0)
        stop(.again)
    }

    // MARK: Running

    /// Starts the next piece of work if there is any and nothing speaks against it.
    func run() {
        guard running == nil, !quitting, let launchEngine else { return }
        if !wanted.isEmpty {
            // An optional one alone, because live text does not have to wait for it.
            let standard = wanted.intersection(ModelSet.standard.map(\.id)), next = (standard.isEmpty ? wanted : standard).sorted()
            let source = sources[next[0]], sets = next.filter { sources[$0] == source }
            wanted.subtract(sets)
            return launch(
                launchEngine, nil,
                EngineRequest(work: .download, models: store.models, sets: sets, folder: source?.folder, host: source?.host),
                UUID().uuidString, nil)
        }
        guard mayRun(), !queue.isEmpty, store.hasModels else { return }
        let id = queue.removeFirst(), job = UUID().uuidString, output = store.work.appendingPathComponent(job + ".json")
        do {
            try FileManager.default.createDirectory(
                at: store.work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let speech = try decide(try store.find(id))
            try change(id) {
                $0.state = .running
                $0.speech = speech
                $0.job = job
                $0.problem = nil
            }
            let m = try store.find(id)
            let request = EngineRequest(
                work: .transcribe, models: store.models, folder: store.folder(id), output: output, voices: Running.voices(output),
                recording: id,
                revision: (store.transcripts(id).last ?? 0) + 1, job: job, incomplete: m.incomplete, speech: speech)
            launch(launchEngine, id, request, job, output)
        } catch {
            note(id) {
                $0.state = .failed
                $0.problem = error.localizedDescription
            }
        }
    }

    private func launch(_ start: EngineLaunch, _ recording: String?, _ request: EngineRequest, _ job: String, _ output: URL?) {
        running = Running(
            recording: recording, sets: request.sets ?? [], job: job,
            source: recording == nil ? Source(folder: request.folder, host: request.host) : nil, output: output,
            lastSign: clock())
        Log.transcripts.info("Engine starts: \(request.work.rawValue, privacy: .public)")
        do { running!.run = try start(request) { [weak self] in self?.heard($0, job) } } catch {
            running!.last.error = "The transcription program could not be started: \(error.localizedDescription)"
            ended(-1)
        }
    }

    /// An event of an older run must not touch the current one.
    private func heard(_ event: EngineEvent, _ job: String) {
        guard running?.job == job else { return }
        switch event {
        case .message(let m):
            running!.last = m
            if m.written == true { running!.isWritten = true }
            running!.lastSign = clock()
        case .ended(let code): ended(code)
        }
    }

    private func stop(_ intent: Running.Intent) {
        guard let r = running, !r.publishing else { return }
        running!.intent = intent
        r.run?.stop()
    }

    /// Once a second. A program that shows no progress for a long time is stuck, and must not block everything after it.
    func watch() {
        guard let r = running, !r.publishing, r.run?.isRunning == true else { return }
        guard clock() - r.lastSign > (r.recording == nil ? 1800 : 600) else { return }
        running!.last.error = "The transcription program got stuck."
        Log.transcripts.error("Engine is stuck")
        r.run?.kill()
    }

    private func ended(_ code: Int32) {
        guard let r = running, !r.publishing else { return }
        Log.transcripts.info("Engine ended with code \(code)")
        let problem =
            r.isWritten ? nil : r.last.error ?? (r.last.done == true && code == 0 ? nil : "The transcription program stopped unexpectedly.")
        guard let id = r.recording else {
            for id in r.sets { problems[id] = problem }
            if problem == nil {
                let names = ModelSet.all.filter { r.sets.contains($0.id) }.map(\.name).joined(separator: ", ")
                notify(store.hasModels ? "Ready to transcribe" : "Some speech models are still missing", "Installed: \(names)")
            }
            return end()
        }
        guard r.intent == .finish else { return end() }
        if let problem { return failed(id, problem) }
        // Reading and writing the result can take a moment, and a call may begin meanwhile.
        running!.publishing = true
        guard let output = r.output else { return }
        background.async { [store, job = r.job, voices = r.voices!] in
            let result = Result { try store.publish(output, recording: id, job: job) }
            // Only suggestions depend on them, so the transcript counts without.
            if case .success(let t) = result, FileManager.default.fileExists(atPath: voices.path) {
                attempt(Log.transcripts, "Saving the voices") { try store.publishVoices(voices, recording: id, revision: t.revision) }
            }
            DispatchQueue.main.async { self.published(result, id) }
        }
    }

    /// The only way `transcript.md` is written: one at a time and always from what is saved, so that the last one is right.
    func refreshCopy(_ id: String, _ done: @escaping @MainActor @Sendable (Result<URL, any Error>) -> Void = { _ in }) {
        background.async { [store] in
            let copy = Result { try store.refreshCopy(id) }
            if case .failure(let e) = copy {
                Log.transcripts.error("Writing the copy for reading failed: \(Log.kind(e), privacy: .public)")
            }
            DispatchQueue.main.async { done(copy) }
        }
    }

    private func published(_ result: Result<Transcript, any Error>, _ id: String) {
        switch result {
        case .success(let t):
            note(id) { $0 = .init(state: .done, revision: t.revision) }
            refreshCopy(id)
            onTranscript(id)
            notify("Transcript ready", (try? store.find(id))?.title ?? id)
            end()
        case .failure(let e):
            if running?.intent == .cancel {
                note(id) { $0.state = .cancelled }
                end()
            } else {
                failed(id, e.localizedDescription)
            }
        }
    }

    /// Once more in case it was bad luck, then it is left to the user. An older transcript stays.
    private func failed(_ id: String, _ problem: String) {
        var again = false
        Log.transcripts.error("No transcript this time")
        note(id) {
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
        // Normally moved away already.
        for file in [r.output, r.voices].compactMap(\.self) { try? FileManager.default.removeItem(at: file) }
        r.waiters.forEach { $0() }
        run()
        onChange()
    }

    /// For changes that must not hold up the work. If one is lost, the next start puts it right.
    private func note(_ id: String, _ work: (inout Recording.Processing) -> Void) {
        attempt(Log.transcripts, "Noting the state of a transcript") { try change(id, work) }
    }

    private func change(_ id: String, _ work: (inout Recording.Processing) -> Void) throws {
        var m = try store.find(id)
        guard m.transcript != nil else { throw StorageError("\(id) was not meant to be transcribed.") }
        work(&m.transcript!)
        try store.save(m)
    }
}
