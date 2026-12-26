import AforesaidCore
import AVFoundation
import Foundation

/// Decides what is recorded. The menu bar, the CLI and later the browser page all go through it. Main queue only.
final class Controller {
    let store: Store
    private(set) var settings: Settings
    private var policy: CallPolicy
    private var recorder: Recorder?
    private var meeting: Meeting?
    private var kind = CallPolicy.Recording.none
    private var problems: [String] = []
    private var told: Set<String> = []
    /// Everyone waiting for the running check. They all get the same answer.
    private var waiting: [([Check]) -> Void] = []
    /// Meetings that have ended but whose files are not complete yet.
    private var closing: Set<String> = []
    private var whenClosed: [() -> Void] = []
    private var quitting = false
    private(set) var jobs: Jobs!
    var onChange: () -> Void = {}
    /// `meeting` is set when the notification is about the current recording.
    var notify: (_ title: String, _ body: String, _ meeting: String?) -> Void = { _, _, _ in }

    init(store: Store) throws {
        self.store = store
        try store.prepare()
        settings = try store.loadSettings()
        policy = CallPolicy(apps: settings.apps)
        jobs = Jobs(store: store) { [unowned self] in !isBusy && !quitting }
        jobs.onChange = { [unowned self] in onChange() }
        jobs.notify = { [unowned self] in notify($0, $1, nil) }
        let interrupted = try store.recover(transcribe: settings.transcribe)
        try jobs.recover()
        for var m in interrupted {
            problems.append("The recording \(m.id) was interrupted. The audio until then is kept.")
            let damaged = unreadableAudio(in: m.id)
            if !damaged.isEmpty {
                m.warnings.append("Cannot be played: \(damaged.joined(separator: ", ")).")
                try store.save(m)
            }
        }
        let lost = store.unreadable()
        if !lost.isEmpty { problems.append("These folders have no readable meeting.json: \(lost.joined(separator: ", ")).") }
    }

    private func unreadableAudio(in id: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: store.folder(id), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "caf" && (try? AVAudioFile(forReading: $0)) == nil }.map(\.lastPathComponent).sorted()
    }

    // MARK: State

    var status: AgentStatus {
        let s = recorder?.snapshot, active = settings.isActive(at: Date())
        let state: AgentStatus.State
        if let s { state = s.paused ? .paused : s.started ? .recording : .starting } else { state = active ? .waiting : .off }
        func sound(_ peak: Float?, _ receiving: Bool?) -> AgentStatus.Sound? {
            peak.map { .init(level: $0 > 0 ? Double(20 * log10($0)).rounded() : nil, receiving: receiving ?? false) }
        }
        let custom = Set(settings.customApps.map(\.id))
        return AgentStatus(
            state: state, automatic: settings.automatic, suspendedUntil: settings.suspendedUntil.flatMap { $0 > Date() ? $0 : nil },
            apps: settings.apps.map {
                .init(id: $0.id, name: $0.name, automatic: settings.isAutomatic($0), inCall: policy.inCall($0.id), custom: custom.contains($0.id))
            },
            meeting: meeting, mic: sound(s?.micPeak, s?.micReceiving), remote: sound(s?.remotePeak, s?.remoteReceiving),
            micDevice: s?.micDevice, work: jobs.status, problems: problems + (s?.warnings ?? []))
    }

    private var clock: Double { ProcessInfo.processInfo.systemUptime }

    /// Once a second.
    func tick() {
        guard !quitting else { return }
        look()
        if let failure = recorder?.snapshot.failure {
            policy.userStopped(kind)
            report("Recording stopped because it could not be written: \(failure)")
            finish("the disk could not be written")
        }
        jobs.watch()
        guard let recorder, let id = meeting?.id else { jobs.run(); return onChange() }
        let s = recorder.snapshot
        for warning in s.warnings where told.insert(warning).inserted { notify("Check the recording", warning, id) }
        if case .call(let app) = kind, policy.unseen(app, at: clock) > 60, told.insert("unknown").inserted {
            notify("Still recording", "macOS does not say whether the call is over. Stop the recording yourself if it is.", id)
        }
        if kind == .manual, !s.paused, s.remoteQuiet > 600, told.insert("stale").inserted {
            notify("Still recording", "Nobody else has been heard for ten minutes.", id)
        }
        onChange()
    }

    /// Checks all call apps once and acts on it.
    private func look() {
        let seen = CallDetector.look(at: settings.apps) { policy.inCall($0) }
        for action in policy.tick(seen: seen, at: clock, automatic: settings.automaticApps(at: Date()), recording: kind) {
            switch action {
            case .start(let app):
                do { try begin(.call(app: app)) } catch {
                    policy.userStopped(.call(app: app))  // do not try again every second during this call
                    report("This call is not being recorded: \(error.localizedDescription)")
                }
            case .stop(let why): finish(why)
            }
        }
    }

    private func report(_ text: String) {
        problems.append(text)
        notify("Aforesaid", text, nil)
    }

    // MARK: Recording

    private func begin(_ new: CallPolicy.Recording) throws {
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        guard permission != .notDetermined else {
            check { _ in }  // shows the questions, unless they are already on screen
            throw APIError("macOS is asking whether Aforesaid may record. Allow it, then try again.")
        }
        guard permission == .authorized else {
            throw APIError("Aforesaid may not use the microphone. Allow it in System Settings > Privacy & Security > Microphone.")
        }
        let free = try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < 1_000_000_000 { throw APIError("Less than 1 GB of disk space is free.") }

        var app: CallApp?
        if case .call(let id) = new { app = settings.apps.first { $0.id == id } }
        // Outside a call it is not known yet which app matters, so every known one is recorded, but never all sound.
        let source = Recorder.Source(name: app?.name ?? "the call", programs: app?.programs ?? settings.apps.flatMap(\.programs),
                                     expected: app != nil, uncertain: app?.signal == .audio)
        let m = try store.create(title: app.map { "\($0.name) call" } ?? "Recording", app: app?.id ?? "",
                                 startedBy: app == nil ? "you" : "call", at: Date())
        do { recorder = try Recorder(folder: store.folder(m.id), source: source) } catch {
            try? FileManager.default.removeItem(at: store.folder(m.id))
            throw error
        }
        jobs.makeRoom()
        meeting = m
        kind = new
        told = []
        problems = []
        notify("Recording", m.title, m.id)
        onChange()
    }

    /// Lets go of the recorder at once, so the next meeting can start, and completes the files in the background.
    private func finish(_ why: String, discard: Bool = false, _ done: @escaping (Result<Meeting, Error>) -> Void = { _ in }) {
        guard let recorder, var m = meeting else { return done(.failure(APIError("Nothing is being recorded."))) }
        self.recorder = nil
        meeting = nil
        kind = .none
        closing.insert(m.id)
        m.endedAt = Date()
        m.stoppedBecause = why
        recorder.stop { [self] last in
            m.state = .recorded
            m.heardMic = last.heardMic
            m.heardRemote = last.heardRemote
            m.warnings = last.warnings
            if last.failure != nil || last.lost { m.incomplete = true }
            // Queued in the same step, so that a crash right now cannot lose the transcript.
            if settings.transcribe { m.transcript = .init(state: .queued) }
            if let failure = last.failure { m.warnings.append("The recording is not complete: \(failure)") }
            do {
                if discard {
                    try FileManager.default.removeItem(at: store.folder(m.id))
                } else {
                    try store.save(m)
                    notify(last.failure == nil ? "Recording saved" : "Recording saved, but not complete", "\(m.title), \(Int((m.seconds ?? 0) / 60)) min", nil)
                }
                done(.success(m))
            } catch {
                report("The recording \(m.id) could not be completed: \(error.localizedDescription)")
                done(.failure(error))
            }
            closing.remove(m.id)
            if !discard { jobs.queued(m) }
            if closing.isEmpty { whenClosed.forEach { $0() }; whenClosed = [] }
            onChange()
        }
        onChange()
    }

    // MARK: What the user can do

    func start() throws -> Meeting {
        guard !quitting else { throw APIError("Aforesaid is closing.") }
        if let meeting { throw APIError("\(meeting.id) is already being recorded.") }
        look()  // a call may have begun since the last check, and may just have been started
        if let meeting { return meeting }
        // During a call this is simply that call's recording, so it also ends with the call.
        let app = policy.claim(at: clock)
        try begin(app.map { .call(app: $0) } ?? .manual)
        return meeting!
    }

    /// Commands name the recording they mean. By the time they arrive, another one may be running.
    private func expect(_ id: String) throws {
        guard let meeting else { throw APIError("Nothing is being recorded.") }
        guard meeting.id == id else { throw APIError("\(id) is over. \(meeting.id) is being recorded now and was not changed.") }
    }

    func stop(_ id: String, discard: Bool = false, _ done: @escaping (Result<Meeting, Error>) -> Void = { _ in }) {
        do { try expect(id) } catch { return done(.failure(error)) }
        policy.userStopped(kind)
        finish("you stopped it", discard: discard, done)
    }

    func setPaused(_ id: String, _ paused: Bool, _ done: @escaping () -> Void = {}) throws {
        try expect(id)
        recorder?.setPaused(paused) { [self] in done(); onChange() }
    }

    private func change(_ work: (inout Settings) throws -> Void) throws {
        var new = settings
        try work(&new)
        try store.write(new, to: store.settingsFile)
        settings = new
        policy.setApps(new.apps)
        onChange()
    }

    func setAutomatic(_ request: AutomaticRequest) throws { try change { $0.apply(request) } }
    func setApp(_ request: AppRequest) throws { try change { try $0.apply(request) } }
    func removeApp(_ id: String) throws {
        if kind == .call(app: id) { throw APIError("A call of this app is being recorded.") }
        try change { try $0.removeApp(id) }
    }

    func delete(_ id: String, _ done: @escaping (Result<Void, Error>) -> Void) {
        do { try checkDelete(id) } catch { return done(.failure(error)) }
        jobs.cancel(id, deleting: true) { [self] result in done(result.flatMap { Result { try checkDelete(id); try store.delete(id) } }) }
    }

    private func checkDelete(_ id: String) throws {
        guard id != meeting?.id, !closing.contains(id) else { throw APIError("\(id) is still being recorded. Stop or discard it first.") }
        _ = try store.find(id)
    }

    var latestTranscript: URL? {
        ((try? store.list()) ?? []).first { $0.transcript?.revision != nil }.map { store.folder($0.id).appendingPathComponent("transcript.md") }
    }

    var isBusy: Bool { recorder != nil || !closing.isEmpty }

    /// Starts nothing new, saves everything that is open, then calls `done`.
    func finishBeforeQuitting(_ done: @escaping () -> Void) {
        quitting = true
        jobs.quit()
        if recorder != nil { finish("Aforesaid was closed") }
        if closing.isEmpty { done() } else { whenClosed.append(done) }
    }

    func reportServerFailure(_ text: String) { report("The aforesaid command does not work until you restart Aforesaid: \(text)") }

    // MARK: Checks

    func check(_ done: @escaping ([Check]) -> Void) {
        waiting.append(done)
        guard waiting.count == 1 else { return }
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            let audio = testSystemAudio()
            DispatchQueue.main.async { [self] in
                let free = (try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage) ?? 0
                let seen = CallDetector.look(at: settings.apps) { policy.inCall($0) }
                let unknown = settings.apps.filter { (seen[$0.id] ?? nil) == nil }.map(\.name)
                let calls = settings.apps.filter { policy.inCall($0.id) }.map(\.name)
                let result = [
                    Check("Microphone", granted, granted ? "Allowed. Using \(deviceName(defaultDevice(input: true)))."
                        : "Allow Aforesaid in System Settings > Privacy & Security > Microphone."),
                    audio,
                    Check("Disk space", free > 5_000_000_000, "\(free / 1_000_000_000) GB free."),
                    Check("Call detection", unknown.isEmpty, !unknown.isEmpty ? "macOS did not answer for \(unknown.joined(separator: ", "))."
                        : calls.isEmpty ? "No call right now." : "In a call: \(calls.joined(separator: ", "))."),
                ]
                let all = waiting
                waiting = []
                all.forEach { $0(result) }
            }
        }
    }
}
