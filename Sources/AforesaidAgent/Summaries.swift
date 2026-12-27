import AforesaidCore
import Foundation

/// Has summaries written, one at a time. The file in the recording says what is wanted, so a restart goes on with it.
@MainActor
final class Summaries {
    private struct Running {
        var recording: String
        var job = UUID()
        var since: Double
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
    var notify: (_ title: String, _ body: String) -> Void = { _, _ in }

    init(store: Store, mac: Mac, settings: @escaping () -> SummarySettings, isQuiet: @escaping () -> Bool) {
        self.store = store
        self.mac = mac
        self.settings = settings
        self.isQuiet = isQuiet
    }

    func recover() throws {
        for m in try store.list() where (try? store.summary(m.id))?.state == .queued { queue.append((m.id, false)) }
    }

    // MARK: What is wanted

    /// The user wants it now.
    func add(_ id: String) throws {
        guard settings().tool != nil else {
            throw APIError("Choose first which program writes summaries: in the settings, or with aforesaid config --summary.")
        }
        guard try store.find(id).transcript?.revision != nil else { throw APIError("\(id) has no transcript yet.") }
        if running?.recording == id { return }
        try want(id)
        queue.removeAll { $0.recording == id }
        queue.insert((id, true), at: 0)
        run()
    }

    /// There is a new transcript. A summary that is there already may have been read or changed, so it stays.
    func transcribed(_ id: String) {
        guard settings().automatic, settings().tool != nil, (try? store.summary(id)) == nil else { return }
        guard attempt(Log.summaries, "Noting that a summary is wanted", { try want(id) }) != nil else { return }
        queue.append((id, false))
        run()
    }

    private func want(_ id: String) throws {
        var s = try store.summary(id) ?? Summary(state: .queued)
        s.state = .queued
        s.problem = nil
        s.begun = nil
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
        s.begun = (s.begun ?? 0) + 1
        attempt(Log.summaries, "Noting that a summary begins") { try store.save(s, for: id) }
        running = Running(recording: id, since: mac.clock())
        let job = running!.job
        background.async { [store, weak self] in
            let text = Result { () -> (revision: Int, input: String) in
                let m = try store.find(id)
                guard let revision = m.transcript?.revision else { throw StorageError("There is no transcript.") }
                let transcript = try store.transcript(id, revision)
                guard !transcript.lines.isEmpty else { throw StorageError("Nothing was said in this recording.") }
                return (revision, Summary.instructions(transcript.markdown(m, try store.names(id, revision)), wishes: settings.wishes))
            }
            DispatchQueue.main.async { self?.start(text, settings, id, job) }
        }
    }

    private func start(_ text: Result<(revision: Int, input: String), any Error>, _ settings: SummarySettings, _ id: String, _ job: UUID) {
        guard running?.job == job else { return }
        do {
            let (revision, input) = try text.get()
            let name = SummaryTool.all.first { $0.id == settings.tool }?.name ?? "your command"
            running!.run = try mac.summarize(settings, input) { [weak self] result in
                guard let self, running?.job == job else { return }
                running = nil
                do {
                    try finish(id, try result.get(), by: name, revision: revision)
                    notify("Summary ready", (try? store.find(id))?.title ?? id)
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
