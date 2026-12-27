import AforesaidCore
import Foundation

/// Live text of the current recording. A separate program reads the recording's files while they grow. This only starts it,
/// keeps what it says and passes it on. The recording does not depend on any of it.
@MainActor
final class Live {
    enum Event {
        /// Everything so far. Replaces what was sent before.
        case all(LiveText)
        case segment(LiveSegment)
        /// By line. Comes after its line.
        case translated([Int: LineTranslation])
        /// Nothing new for a while. Also shows whether someone still listens.
        case quiet
        case end
    }
    private struct Session {
        var recording: String
        /// Tells late messages of an earlier program apart.
        var job = UUID()
        var text: LiveText
        var file: LiveFile
        var run: (any EngineRun)?
        var heard = false
        /// Speakers from before the program started this time.
        var speakersBefore = 0
        var lastSign = 0.0
        var failures = 0
        var startAt = 0.0
        /// When the recording was complete. The program then has a moment to finish the last sentence.
        var over: Double?
        /// The program has said everything, perhaps before we heard that the recording is over.
        var finished = false
    }
    private let store: Store
    private let launch: EngineLaunch?
    private let clock: () -> Double
    /// False while the models are being downloaded, because that can take long and nothing else may use them.
    private let mayStart: () -> Bool
    private var session: Session?
    /// Text of earlier ones that is not on the disk yet.
    private var unsaved: [String: (job: UUID, text: LiveText)] = [:]
    /// One for all files, so that nothing is mixed up when live text is switched off and on again.
    let writing = DispatchQueue(label: "aforesaid.live", qos: .utility)
    private var watchers: [UUID: (Event) -> Void] = [:]
    private var lastBeat = 0.0
    var onSegment: (_ recording: String, LiveSegment) -> Void = { _, _ in }
    /// Nothing more is said in this one.
    var onEnd: (_ recording: String) -> Void = { _ in }
    /// What is translated already, for whoever begins to follow.
    var translations: (_ recording: String, LiveText) -> [Int: LineTranslation] = { _, _ in [:] }

    static let tries = 3, patience = 60.0, lastWords = 10.0, places = 8

    init(store: Store, engine: EngineLaunch?, clock: @escaping () -> Double, mayStart: @escaping () -> Bool) {
        self.store = store
        launch = engine
        self.clock = clock
        self.mayStart = mayStart
    }

    // MARK: State

    var isBusy: Bool { session != nil }
    var state: AgentStatus.LiveState {
        guard let s = session, launch != nil else { return .off }
        if s.failures >= Self.tries { return .failed }
        if s.run != nil || s.finished { return s.heard ? .running : .starting }
        return store.hasModels ? .starting : .missing
    }
    /// The recording it is about, also for a moment after its end.
    var recording: String? { session?.recording }
    func text(of id: String) -> LiveText {
        if let s = session, s.recording == id { return s.text }
        return unsaved[id]?.text ?? store.liveText(id)
    }

    // MARK: The recording

    func begin(_ id: String) {
        if session?.recording == id { return }
        end()
        guard launch != nil else { return }
        guard let file = attempt(Log.transcripts, "Opening the file for live text", { try LiveFile(store.liveFile(id), writing) }) else {
            return
        }
        // There is some already if live text was switched off and on again.
        session = Session(recording: id, text: text(of: id), file: file)
        start()
    }

    /// The recording is complete on disk. The program sees that by itself.
    func recordingIsOver(_ id: String) {
        guard session?.recording == id else { return }
        if session!.run == nil { end() } else { session!.over = clock() }
    }

    /// At once, without the last words.
    func end() {
        guard let s = session else { return }
        session = nil
        s.run?.kill()
        var text = s.text
        text.dropUnfinished()
        let id = s.recording, job = UUID()
        unsaved[id] = (job, text)
        writing.async { [weak self] in
            DispatchQueue.main.async {
                if self?.unsaved[id]?.job == job { self?.unsaved[id] = nil }
                self?.store.changed()  // the search reads the file
            }
        }
        tell(.end)
        watchers = [:]
        onEnd(id)
    }

    /// Nothing of it may be shown any more, also not what is still on its way.
    func forget(recording id: String) {
        if session?.recording == id { end() }
        unsaved[id] = nil
    }

    /// Before quitting, after everything that matters more.
    func waitUntilSaved() {
        // The last sentences are small, but a broken disk must not keep the app open.
        let saved = DispatchSemaphore(value: 0)
        writing.async { saved.signal() }
        if saved.wait(timeout: .now() + 2) == .timedOut { Log.transcripts.error("Live text was not saved completely") }
    }

    /// The models are about to be downloaded or repaired. It goes on by itself afterwards. The last words after a recording take only
    /// seconds, so the download waits for them.
    func makeWay() {
        guard let s = session, let run = s.run, s.over == nil, !s.finished else { return }
        session!.job = UUID()  // its end is no crash
        session!.run = nil
        run.kill()
        session!.text.dropUnfinished()
        watchers.values.forEach(sendAll)
    }

    /// Once a second.
    func tick() {
        guard let s = session else { return }
        if clock() - lastBeat >= 15 {
            lastBeat = clock()
            tell(.quiet)
        }
        if let over = s.over, clock() - over > Self.lastWords {
            Log.transcripts.error("Live text did not finish in time")
            return end()
        }
        if s.run == nil { return start() }
        if clock() - s.lastSign > Self.patience {
            Log.transcripts.error("Live text is stuck")
            s.run?.kill()
        }
    }

    // MARK: The program

    private func start() {
        guard let launch, let s = session, s.run == nil, !s.finished, s.failures < Self.tries, clock() >= s.startAt, store.hasModels,
            mayStart()
        else {
            return
        }
        let job = UUID()
        session!.job = job
        session!.lastSign = clock()
        session!.heard = false
        session!.speakersBefore = s.text.speakers
        let request = EngineRequest(work: .live, models: store.models, folder: store.folder(s.recording), from: s.text.resume)
        do { session!.run = try launch(request) { [weak self] in self?.heard($0, job) } } catch { failed() }
    }

    private func heard(_ event: EngineEvent, _ job: UUID) {
        guard session?.job == job else { return }
        switch event {
        case .message(let m):
            session!.lastSign = clock()
            session!.heard = true
            if m.done == true { session!.finished = true }
            guard var part = m.live, part.isSound else { return }
            part.moveSpeakers(by: session!.speakersBefore)
            session!.text.add(part)
            // Saved again once the speaker is known. The later one counts.
            if part.state != .speaking, !part.lines.isEmpty { session!.file.add(part) }
            tell(.segment(part))
            onSegment(session!.recording, part)
        case .ended(let code):
            session!.run = nil
            if session!.over != nil { return end() }
            if session!.finished { return }
            Log.transcripts.error("Live text stopped with code \(code)")
            failed()
        }
    }

    private func failed() {
        session!.failures += 1
        session!.startAt = clock() + 5
        session!.text.dropUnfinished()
        watchers.values.forEach(sendAll)
    }

    // MARK: Watching

    /// Sends everything so far and then every change. False if there is nothing to follow or too many follow already.
    func watch(_ id: String, _ watcher: UUID, _ send: @escaping (Event) -> Void) -> Bool {
        guard session?.recording == id, watchers.count < Self.places else { return false }
        watchers[watcher] = send
        sendAll(send)
        return true
    }
    private func sendAll(_ send: (Event) -> Void) {
        guard let s = session else { return }
        send(.all(s.text))
        send(.translated(translations(s.recording, s.text)))
    }
    /// Only for the line that still says this.
    func translated(_ id: String, _ line: Int, _ original: String, _ result: LineTranslation) {
        guard let s = session, s.recording == id, s.text.doneLines.contains(where: { $0.id == line && $0.text == original }) else { return }
        tell(.translated([line: result]))
    }
    func forget(_ watcher: UUID) { watchers[watcher] = nil }
    private func tell(_ event: Event) { for send in Array(watchers.values) { send(event) } }
}

/// Adds finished sentences to `live.jsonl`. On a queue of its own, because a disk can be slow. If that fails, only the live text
/// is lost, and the transcript is made from the sound anyway.
final class LiveFile: Sendable {
    private let handle: FileHandle
    private let queue: DispatchQueue

    init(_ url: URL, _ queue: DispatchQueue) throws {
        self.queue = queue
        let file = open(url.path, O_RDWR | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw StorageError("\(url.lastPathComponent) could not be opened: \(String(cString: strerror(errno)))") }
        handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        // A crash can leave half a line, which must not spoil the next one.
        let size = try handle.seekToEnd()
        if size > 0 {
            try handle.seek(toOffset: size - 1)
            if try handle.read(upToCount: 1) != Data("\n".utf8) { try handle.write(contentsOf: Data("\n".utf8)) }
        }
    }

    func add(_ part: LiveSegment) {
        queue.async { [handle] in
            attempt(Log.transcripts, "Saving live text") { try handle.write(contentsOf: JSON.line(part)) }
        }
    }
}
