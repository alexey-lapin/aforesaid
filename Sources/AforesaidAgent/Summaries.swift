import AforesaidCore
import Foundation

/// Has summaries written, one at a time. The file in the recording says what is wanted, so a restart goes on with it.
@MainActor
final class Summaries {
    private struct Running {
        var recording: String
        var job = UUID()
        var since: Double
        var wantsTitle = false
        /// Nil while the transcript is being read.
        var run: (any CommandRunning)?
    }
    static let patience = 900.0, tries = 2

    private let store: Store
    private let mac: Mac
    private let settings: () -> SummarySettings
    /// What nobody asked for right now waits while something is being recorded.
    private let isQuiet: () -> Bool
    private var queue: [(recording: String, asked: Bool)] = []
    private var running: Running?
    private let background = DispatchQueue(label: "aforesaid.summaries", qos: .utility)
    /// Gives the recording this title, unless it has one from the user by now.
    var name: (_ id: String, _ title: String) throws -> Void = { _, _ in }
    var notify: (_ title: String, _ body: String) -> Void = { _, _ in }

    init(store: Store, mac: Mac, settings: @escaping () -> SummarySettings, isQuiet: @escaping () -> Bool) {
        self.store = store
        self.mac = mac
        self.settings = settings
        self.isQuiet = isQuiet
    }

    func recover() throws {
        for m in try store.list() {
            if let s = try? store.summary(m.id), s.state == .queued { queue.append((m.id, false)) }
        }
    }

    // MARK: What is wanted

    /// The user wants it now.
    func add(_ id: String) throws {
        guard settings().command != nil else {
            throw APIError("Say first which command writes summaries: in the settings, or with aforesaid config --summary-command.")
        }
        guard try store.find(id).transcript?.revision != nil else { throw APIError("\(id) has no transcript yet.") }
        if running?.recording == id { return }
        try want(id, automatic: false)
        queue.removeAll { $0.recording == id }
        queue.insert((id, true), at: 0)
        run()
    }

    /// There is a new transcript. A summary that is there already may have been read or changed, so it stays.
    func transcribed(_ id: String) {
        guard settings().automatic, (try? store.summary(id)) == nil else { return }
        guard attempt(Log.summaries, "Noting that a summary is wanted", { try want(id, automatic: true) }) != nil else { return }
        queue.append((id, false))
        run()
    }

    private func want(_ id: String, automatic: Bool) throws {
        var s = try store.summary(id) ?? Summary(state: .queued)
        s.state = .queued
        s.problem = nil
        s.begun = nil
        s.receiver = settings().receiver
        s.automatic = automatic ? true : nil
        try store.save(s, for: id)
    }

    /// Written elsewhere, by hand or by an agent.
    func keep(_ text: String, for id: String) throws {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines), m = try store.find(id)
        guard !clean.isEmpty else { throw APIError("The summary is empty.") }
        forget(id)
        try finish(id, clean, by: "you", revision: m.transcript?.revision)
        run()
    }

    func cancel(_ id: String) throws {
        guard var s = try store.summary(id), s.state == .queued else { return }
        forget(id)
        s.state = s.text == nil ? .failed : .done
        s.problem = s.text == nil ? "Cancelled." : nil
        try store.save(s, for: id)
        run()
    }

    func forget(_ id: String) {
        queue.removeAll { $0.recording == id }
        if running?.recording == id { drop() }
    }

    // MARK: Working

    /// Once a second.
    func tick() {
        if let r = running, mac.clock() - r.since > Self.patience {
            drop()
            failed(r.recording, "It took longer than 15 minutes.")
        }
        run()
    }

    /// It goes on at the next start.
    func quit() {
        queue = []
        drop()
    }

    private func drop() {
        running?.run?.kill()
        running = nil
    }

    private func run() {
        guard running == nil, let at = queue.firstIndex(where: { $0.asked || isQuiet() }) else { return }
        let id = queue.remove(at: at).recording, settings = settings()
        guard var s = try? store.summary(id), s.state == .queued else { return run() }
        guard s.begun ?? 0 < Self.tries else { return failed(id, "Aforesaid was closed while it was being written.") }
        if let changed = changed(s, settings) { return failed(id, changed) }
        s.begun = (s.begun ?? 0) + 1
        // Without this note, every start of the app could send the text again.
        do { try store.save(s, for: id) } catch { return failed(id, error.localizedDescription) }
        running = Running(recording: id, since: mac.clock())
        let wantsTitle = settings.title == true && (try? store.find(id))?.titleFrom != nil
        running!.wantsTitle = wantsTitle
        let job = running!.job, wanted = s
        background.async { [store, weak self] in
            let text = Result { () -> (revision: Int, input: String) in
                let m = try store.find(id)
                guard let revision = m.transcript?.revision else { throw StorageError("There is no transcript.") }
                let transcript = try store.transcript(id, revision)
                guard !transcript.lines.isEmpty else { throw StorageError("Nothing was said in this recording.") }
                let names = try store.names(id, revision)
                return (revision, Summary.input(transcript, of: m, names: names, settings: settings, wantsTitle: wantsTitle))
            }
            DispatchQueue.main.async { self?.start(text, wanted, settings, id, job) }
        }
    }

    /// The user chose who gets the text. If that is no longer so, nobody does.
    private func changed(_ wanted: Summary, _ then: SummarySettings) -> String? {
        let now = settings()
        guard wanted.receiver == now.receiver, then.receiver == now.receiver else {
            return "The command for summaries was changed before it began."
        }
        return wanted.automatic == true && !now.automatic ? "Automatic summaries were switched off before it began." : nil
    }

    private func start(
        _ text: Result<(revision: Int, input: String), any Error>, _ wanted: Summary, _ settings: SummarySettings, _ id: String, _ job: UUID
    ) {
        guard running?.job == job else { return }
        do {
            if let changed = changed(wanted, settings) { throw StorageError(changed) }
            let (revision, input) = try text.get()
            running!.run = try mac.summarize(settings, input) { [weak self] result in
                guard let self, let now = running, now.job == job else { return }
                running = nil
                do {
                    let answer = try result.get(), parts = now.wantsTitle ? Summary.parts(of: answer) : (title: nil, text: answer)
                    guard !parts.text.isEmpty else { throw StorageError("The command wrote only a title.") }
                    try finish(id, parts.text, by: settings.program, revision: revision)
                    if let title = parts.title { attempt(Log.summaries, "Giving a recording its title") { try name(id, title) } }
                    let m = try? store.find(id)
                    // A made-up title says what the call was about, and others may see the screen.
                    notify(
                        "Summary ready",
                        m.map { $0.titleFrom == .summary ? "For a recording of \($0.sources?.first ?? "your microphone")." : $0.title }
                            ?? id)
                } catch { failed(id, error.localizedDescription) }
                run()
            }
        } catch {
            running = nil
            failed(id, error.localizedDescription)
            run()
        }
    }

    private func finish(_ id: String, _ text: String, by name: String, revision: Int?) throws {
        var s = Summary(state: .done)
        s.text = text
        s.madeBy = name
        s.revision = revision
        s.createdAt = mac.date()
        try store.save(s, for: id)
    }

    /// Left to the user, because each try can cost money. An older summary stays.
    private func failed(_ id: String, _ problem: String) {
        Log.summaries.error("No summary this time")
        attempt(Log.summaries, "Noting that a summary failed") {
            guard var s = try store.summary(id) else { return }
            s.state = .failed
            s.problem = problem
            try store.save(s, for: id)
        }
        notify("No summary", problem)
    }
}
