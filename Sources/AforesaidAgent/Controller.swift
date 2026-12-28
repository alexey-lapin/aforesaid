import AVFoundation
import AforesaidCore
import Foundation

/// Decides what is recorded. The menu bar, the CLI and later the browser page all go through it.
@MainActor
final class Controller {
    let store: Store
    let mac: Mac
    private(set) var settings: Settings
    private var policy: CallPolicy
    private var recorder: (any RecordingRun)?
    private var recording: Recording?
    private var kind = CallPolicy.Origin.none
    private var problems: [String] = []
    private var told: Set<String> = []
    private let checks: Checks
    /// Recordings that have ended but whose files are not complete yet.
    private var closing: Set<String> = []
    /// Recordings that are being deleted, also from the search, and how often that was asked for.
    private var deleting: [String: Int] = [:]
    private var whenClosed: [() -> Void] = []
    private var quitting = false
    /// Recordings whose final note could not be written yet, for example because the disk is full.
    private var unsaved: [Recording] = []
    /// Set while the Mac goes to sleep and sleeps, so that nothing starts again just before it does.
    private var asleepSince: Double?
    let oldSound: OldSound
    private(set) var jobs: Jobs!
    private(set) var live: Live!
    private(set) var translations: Translations!
    private(set) var summaries: Summaries!
    private(set) var search: Search!
    /// When the current recording began, by `clock`.
    private var begunAt = 0.0
    let playback: Playback
    let approval: Approval
    var onChange: () -> Void = {}
    /// `recording` is set when the notification is about the current recording.
    var notify: (_ title: String, _ body: String, _ recording: String?) -> Void = { _, _, _ in }

    init(store: Store, mac: Mac = .real) throws {
        self.store = store
        self.mac = mac
        playback = Playback(store: store, mac: mac)
        approval = Approval(show: mac.approve, choose: mac.chooseModelFolder)
        checks = Checks(mac: mac, folder: store.root)
        oldSound = OldSound(store: store, mac: mac, playback: playback)
        try store.prepare()
        settings = try store.loadSettings()
        // From now on, a missing file means that the user's choices were lost.
        if !FileManager.default.fileExists(atPath: store.settingsFile.path) { try store.write(settings, to: store.settingsFile) }
        policy = CallPolicy(apps: settings.apps)
        jobs = Jobs(store: store, engine: mac.engine, clock: mac.clock) { [weak self] in
            self.map { !$0.isBusy && !$0.quitting && !$0.live.isBusy } ?? false
        }
        live = Live(store: store, engine: mac.engine, clock: mac.clock) { [weak self] in self?.jobs.status.models == .ready }
        translations = Translations(store: store, mac: mac) { [weak self] in self.map { !$0.isBusy && !$0.quitting } ?? false }
        live.onSegment = { [weak self] in self?.translations.said($1, in: $0) }
        live.onEnd = { [weak self] in self?.translations.spokenEnd($0) }
        live.translations = { [weak self] in self?.translations.live($1, of: $0) ?? [:] }
        translations.onLive = { [weak self] in self?.live.translated($0, $1, $2, $3) }
        translations.onSettled = { [weak self] in self?.jobs.refreshCopy($0) }
        summaries = Summaries(store: store, mac: mac, settings: { [weak self] in self?.settings.summary ?? .init() }) { [weak self] in
            self.map { !$0.isBusy } ?? false
        }
        search = Search(store: store, clock: mac.clock) { [weak self] in self.map { !$0.isBusy && !$0.quitting } ?? false }
        summaries.notify = { [weak self] in self?.notify($0, $1, nil) }
        jobs.choice = { [weak self] in self?.settings.speech ?? .automatic }
        jobs.modelHost = { [weak self] in self?.settings.modelHost }
        jobs.liveLines = { [weak self] in self?.live.text(of: $0).doneLines ?? [] }
        jobs.onTranscript = { [weak self] in
            self?.translations.look(at: $0)
            self?.summaries.transcribed($0)
        }
        jobs.onChange = { [weak self] in self?.onChange() }
        jobs.notify = { [weak self] in self?.notify($0, $1, nil) }
        for m in try store.list() where store.hasUnfinishedDeletion(m.id) {
            if attempt(Log.sound, "Settling an interrupted deletion", { try store.settleDeletion(m.id) }) == nil {
                problems.append("Some sound of \(m.id) could not be put back. It is in a hidden folder in the recording's folder.")
            }
        }
        for m in try store.list() {
            // It can have ended between saving voices and looking for those of forgotten people.
            attempt(Log.transcripts, "Removing forgotten voices") { try store.removeForgottenVoices(m.id) }
        }
        let interrupted = try store.recover(transcribe: settings.transcribe)
        try jobs.recover()
        try translations.recover()
        try summaries.recover()
        if FileManager.default.fileExists(atPath: store.work.path) {
            problems.append("Remains of deleted recordings could not be removed. They are in \(store.work.path).")
        }
        for var m in interrupted {
            problems.append("The recording \(m.id) was interrupted. The audio until then is kept.")
            let damaged = unreadableAudio(in: m.id)
            if !damaged.isEmpty {
                m.warnings.append("Cannot be played: \(damaged.joined(separator: ", ")).")
                try store.save(m)
            }
        }
        let lost = store.unreadable()
        if !lost.isEmpty { problems.append("These folders have no readable recording.json: \(lost.joined(separator: ", ")).") }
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
                .init(
                    id: $0.id, name: $0.name, automatic: settings.isAutomatic($0), inCall: policy.inCall($0.id),
                    custom: custom.contains($0.id))
            },
            recording: recording, mic: sound(s?.micPeak, s?.micReceiving), remote: sound(s?.remotePeak, s?.remoteReceiving),
            micDevice: s?.micDevice, work: jobs.status, problems: problems + (s?.warnings ?? []),
            changes: store.changes, live: live.state, liveRecording: live.recording)
    }

    private var clock: Double { mac.clock() }

    /// Once a second.
    func tick() {
        guard !quitting else { return }
        if let since = asleepSince, clock - since > 60 { asleepSince = nil }  // it did not sleep after all
        if asleepSince == nil { look() }
        if !unsaved.isEmpty, Int(clock) % 10 == 0 { saveAgain() }
        if let failure = recorder?.snapshot.failure {
            policy.userStopped(kind)
            report("Recording stopped because it could not be written: \(failure)")
            finish("the disk could not be written")
        }
        jobs.watch()
        live.tick()
        translations.tick()
        summaries.tick()
        search.tick()
        if let recorder, let id = recording?.id {
            examine(recorder.snapshot, id)
        } else {
            jobs.run()
            if !isBusy { oldSound.tick(settings.keeping) }
        }
        onChange()
    }

    /// Tells the user about anything wrong with the running recording, once each.
    private func examine(_ s: Recorder.Snapshot, _ id: String) {
        if clock - s.updated > 20, told.insert("stuck").inserted {
            report("The recording is not responding. Quit Aforesaid and open it again.")
        }
        if case .call(let app) = kind, s.oneSided >= 1800 {
            policy.callIsOver(app)
            notify(
                "Recording stopped",
                "The app used only the microphone or only the speakers for half an hour, so the call seems to be over.", nil)
            return finish("the call seemed to be over")
        }
        if case .call(let app) = kind {
            for other in settings.apps
            where other.id != app && settings.automaticApps(at: Date()).contains(other.id) && policy.inCall(other.id) {
                if told.insert("other-\(other.id)").inserted {
                    notify("Another call is not recorded", "\(other.name) is also in a call. Only one call is recorded at a time.", id)
                }
            }
        }
        for warning in s.warnings where told.insert(warning).inserted { notify("Check the recording", warning, id) }
        if case .call(let app) = kind, policy.unseen(app, at: clock) > 60, told.insert("unknown").inserted {
            notify("Still recording", "macOS does not say whether the call is over. Stop the recording yourself if it is.", id)
        }
        if kind == .manual, !s.paused, s.remoteQuiet > 600, told.insert("stale").inserted {
            notify("Still recording", "Nobody else has been heard for ten minutes.", id)
        }
    }

    /// Checks all call apps once and acts on it.
    private func look() {
        let seen = mac.calls(settings.apps) { policy.inCall($0) }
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
        Log.calls.error("A problem was reported to the user")
        problems.append(text)
        notify("Aforesaid", text, nil)
    }

    // MARK: Recording

    private func begin(_ new: CallPolicy.Origin, only: String? = nil) throws {
        guard let allowed = mac.mayUseMicrophone() else {
            check { _ in }  // shows the questions, unless they are already on screen
            throw APIError("macOS is asking whether Aforesaid may record. Allow it, then try again.")
        }
        guard allowed else {
            throw APIError("Aforesaid may not use the microphone. Allow it in System Settings > Privacy & Security > Microphone.")
        }
        if let free = mac.freeSpace(store.root), free < 1_000_000_000 { throw APIError("Less than 1 GB of disk space is free.") }

        var app: CallApp?
        if case .call(let id) = new { app = settings.apps.first { $0.id == id } }
        // Outside a call it is not known yet which app matters, so all that are switched on are recorded, or the one the user
        // named. Never all sound, and never an app that is switched off.
        let sources = app.map { [$0] } ?? settings.apps.filter { only == nil ? settings.isAutomatic($0) : $0.id == only }
        let source = Recorder.Source(
            name: app?.name ?? "the call", programs: sources.flatMap(\.programs),
            expected: app != nil, uncertain: app?.signal == .audio)
        var m = try store.create(
            title: app.map { "\($0.name) call" } ?? "Recording", app: app?.id ?? "",
            startedBy: app == nil ? "you" : "call", at: Date())
        m.sources = sources.map(\.name)
        attempt(Log.calls, "Noting what is recorded") { try store.save(m) }
        begunAt = clock
        do { recorder = try mac.record(store.folder(m.id), source) } catch {
            attempt(Log.calls, "Removing an empty recording") { try FileManager.default.removeItem(at: store.folder(m.id)) }
            throw error
        }
        Log.calls.notice("Recording starts: \(app == nil ? "by hand" : "call", privacy: .public)")
        jobs.makeRoom()
        recording = m
        translations.begin(m.id, to: settings.translateTo)
        kind = new
        told = []
        problems = []
        notify("Recording", m.title, m.id)
        onChange()
        if settings.live { live.begin(m.id) }  // last, so that nothing waits for it
    }

    /// Lets go of the recorder at once, so the next recording can start, and completes the files in the background.
    private func finish(
        _ why: String, discard: Bool = false, _ done: @escaping @MainActor (Result<Recording, any Error>) -> Void = { _ in }
    ) {
        guard let recorder, var m = recording else { return done(.failure(APIError("Nothing is being recorded."))) }
        self.recorder = nil
        recording = nil
        kind = .none
        closing.insert(m.id)
        m.endedAt = Date()
        m.stoppedBecause = why
        Log.calls.notice("Recording stops: \(why, privacy: .public)")
        if discard {
            live.forget(recording: m.id)
            translations.forget(m.id)
            m.state = .discarding
            attempt(Log.calls, "Noting a deletion") { try store.save(m) }
        }
        let ended = m
        recorder.stop { [self] last in
            var m = ended
            if !discard { m.state = .recorded }
            m.heardMic = last.heardMic
            m.heardRemote = last.heardRemote
            m.warnings = last.warnings
            if last.failure != nil || last.lost { m.incomplete = true }
            // Queued in the same step, so that a crash right now cannot lose the transcript.
            if settings.transcribe { m.transcript = .init(state: .queued) }
            if let failure = last.failure { m.warnings.append("The recording is not complete: \(failure)") }
            do {
                if discard {
                    try store.remove(m.id)
                } else {
                    live.recordingIsOver(m.id)
                    if live.recording != m.id { translations.spokenEnd(m.id) }
                    try store.save(m)
                    jobs.queued(m)
                    // So that it is ready when someone wants to listen. Not while the next call is being recorded.
                    if recording == nil { playback.file(m.id, ahead: true) { _ in } }
                    notify(
                        last.failure == nil ? "Recording saved" : "Recording saved, but not complete",
                        "\(m.title), \(Int((m.seconds ?? 0) / 60)) min." + (m.heardMic ? "" : " You were not heard.")
                            + (m.heardRemote ? "" : " Nobody else was heard."), nil)
                }
                done(.success(m))
            } catch {
                if !discard { unsaved.append(m) }
                report("The recording \(m.id) could not be \(discard ? "deleted" : "completed yet"): \(error.localizedDescription)")
                done(.failure(error))
            }
            closing.remove(m.id)
            settle()
            onChange()
        }
        onChange()
    }

    private func saveAgain() {
        unsaved.removeAll { m in
            guard attempt(Log.calls, "Saving a recording again", { try store.save(m) }) != nil else { return false }
            jobs.queued(m)
            return true
        }
    }

    /// A call does not survive sleep, and the clock that places the audio in time stands still.
    func willSleep() {
        asleepSince = clock
        guard let recorder else { return }
        if recorder.pauseWanted { policy.userStopped(kind) }  // do not record after waking what the user had paused
        finish("the computer went to sleep")
    }
    func didWake() { asleepSince = nil }

    // MARK: What the user can do

    func start(app only: String? = nil) throws -> Recording {
        guard !quitting else { throw APIError("Aforesaid is closing.") }
        guard asleepSince == nil else { throw APIError("The computer is going to sleep. Try again in a moment.") }
        if let recording { throw APIError("\(recording.id) is already being recorded.") }
        if let only, !settings.apps.contains(where: { $0.id == only }) {
            throw APIError("There is no call app \(only). See: aforesaid apps")
        }
        look()  // a call may have begun since the last check, and may just have been started
        if let recording {
            guard only == nil || only == recording.app else { throw APIError("\(recording.id) has just begun recording.") }
            return recording
        }
        // During a call this is simply that call's recording, so it also ends with the call.
        let app = policy.claim(at: clock, among: only.map { [$0] } ?? Set(settings.apps.filter(settings.isAutomatic).map(\.id)))
        try begin(app.map { .call(app: $0) } ?? .manual, only: only)
        return recording!
    }

    /// Commands name the recording they mean. By the time they arrive, another one may be running.
    private func expect(_ id: String) throws {
        guard let recording else { throw APIError("Nothing is being recorded.") }
        guard recording.id == id else { throw APIError("\(id) is over. \(recording.id) is being recorded now and was not changed.") }
    }

    func stop(_ id: String, discard: Bool = false, _ done: @escaping @MainActor (Result<Recording, any Error>) -> Void = { _ in }) {
        do { try expect(id) } catch { return done(.failure(error)) }
        policy.userStopped(kind)
        finish("you stopped it", discard: discard, done)
    }

    func setPaused(_ id: String, _ paused: Bool, _ done: @escaping @MainActor () -> Void = {}) throws {
        try expect(id)
        recorder?.setPaused(paused) { [self] in
            done()
            onChange()
        }
    }

    private func change(_ work: (inout Settings) throws -> Void) throws {
        var new = settings
        // If the file or the choice in it was lost while the app runs, this must not bring back the period from before.
        new.keeping = (try? store.loadSettings().keeping) ?? .forGood
        try work(&new)
        try store.write(new, to: store.settingsFile)
        let isOtherPeriod = settings.keeping != new.keeping
        settings = new
        if isOtherPeriod { store.changed() }
        policy.setApps(new.apps)
        onChange()
    }

    var today: Date { mac.date() }
    func setAutomatic(_ request: AutomaticRequest) throws { try change { $0.apply(request) } }
    func setApp(_ request: AppRequest) throws { try change { try $0.apply(request) } }
    var preferences: Preferences { .init(settings, openAtLogin: mac.opensAtLogin()) }
    func setPreferences(_ request: PreferencesRequest) throws {
        var new = settings
        new.keeping = (try? store.loadSettings().keeping) ?? .forGood
        try new.apply(request)
        if request.speech?.model == .parakeet, !ModelSet.parakeet.isInstalled(in: store.models) {
            throw APIError("\(ModelSet.parakeet.name) is not installed.")
        }
        // Before saving, because macOS may refuse, and a refused change changes nothing.
        if let on = request.openAtLogin, on != mac.opensAtLogin() { try mac.setOpensAtLogin(on) }
        if request.keeping != nil { try oldSound.restart() }
        try change { $0 = new }
        if !new.live { live.end() } else if let recording { live.begin(recording.id) }
    }
    func removeApp(_ id: String) throws {
        if kind == .call(app: id) { throw APIError("A call of this app is being recorded.") }
        try change { try $0.removeApp(id) }
    }

    /// Its title, and whether its sound stays. The folder keeps its name, so that links and notes stay valid.
    func change(_ id: String, _ change: RecordingChange) throws -> Recording {
        guard !closing.contains(id), !unsaved.contains(where: { $0.id == id }) else {
            throw APIError("\(id) is still being saved. Try again in a moment.")
        }
        let isNow = recording?.id == id
        var m = isNow ? recording! : try store.find(id)
        guard m.id == id else { throw APIError("This needs an exact recording ID.") }
        try m.apply(change)
        if change.keepOriginals != nil || change.keepMerged != nil { try oldSound.restart(id) }
        try store.save(m)
        if isNow { recording = m }
        if change.title != nil, m.transcript?.revision != nil { jobs.refreshCopy(id) }
        onChange()
        return m
    }

    // MARK: Translation

    /// Empty is no translation. During a recording it counts from the next sentence on, afterwards for all of it.
    /// `isLive` is what the user saw. It can be over by now.
    func translate(_ id: String, to language: String, isLive: Bool? = nil) throws {
        let m = try store.find(id)
        guard !closing.contains(m.id), isLive != true || recording?.id == m.id else {
            throw APIError("The recording has just ended. Choose again in a moment, then it counts for all of it.")
        }
        try translations.choose(try Translating.checked(language), for: m.id, at: recording?.id == m.id ? clock - begunAt : nil)
        if m.transcript?.revision != nil { jobs.refreshCopy(m.id) }
        onChange()
    }

    func delete(_ id: String, _ done: @escaping (Result<Void, Error>) -> Void) {
        do { try checkDelete(id) } catch { return done(.failure(error)) }
        deleting[id, default: 0] += 1
        func finished(_ result: Result<Void, any Error>) {
            deleting[id] = deleting[id].flatMap { $0 > 1 ? $0 - 1 : nil }
            done(result)
            settle()
        }
        jobs.cancel(id, deleting: true) { [self] result in
            let result = result.flatMap {
                Result {
                    try checkDelete(id)
                    live.forget(recording: id)
                    translations.forget(id)
                    summaries.forget(id)
                    try store.delete(id)
                }
            }
            // Its text is in there too. Also if only the last step of deleting failed.
            guard (try? store.find(id)) == nil else { return finished(result) }
            Task {
                do {
                    try await search.forget(id)
                    finished(result)
                } catch {
                    let problem = APIError("It is deleted, but the search still has its text: \(error.localizedDescription)")
                    finished(result.flatMap { .failure(problem) })
                }
            }
        }
    }

    private func checkDelete(_ id: String) throws {
        guard id != recording?.id, !closing.contains(id) else { throw APIError("\(id) is still being recorded. Stop or discard it first.") }
        _ = try store.find(id)
    }

    var latestTranscript: String? { ((try? store.list()) ?? []).first { $0.transcript?.revision != nil }?.id }

    var isBusy: Bool { recorder != nil || !closing.isEmpty }
    /// Before the app may end.
    var hasToFinish: Bool { isBusy || !deleting.isEmpty }

    /// Starts nothing new, saves everything that is open, then calls `done`.
    func finishBeforeQuitting(_ done: @escaping () -> Void) {
        quitting = true
        jobs.quit()
        live.end()
        summaries.quit()
        if recorder != nil { finish("Aforesaid was closed") }  // first of all, no more sound
        live.waitUntilSaved()
        whenClosed.append(done)
        settle()
    }

    private func settle() {
        guard closing.isEmpty, deleting.isEmpty else { return }
        whenClosed.forEach { $0() }
        whenClosed = []
    }

    func reportServerFailure(_ text: String) { report("The aforesaid command does not work until you restart Aforesaid: \(text)") }

    /// Tests recording for real: permissions, a silent test sound, disk and call detection.
    func check(_ done: @escaping ([Check]) -> Void) { checks.run({ [self] in (settings.apps, policy.inCall) }, done) }
}
