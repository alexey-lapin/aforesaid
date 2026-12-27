import AforesaidCore
import Foundation

/// Translates sentences one after another: first what is being said now, then finished transcripts. Nothing waits for it, and what is
/// missing can always be found out again from the text and the user's choice.
@MainActor
final class Translations {
    private struct Work {
        var recording: String
        var line: Int
        var key: Translated.Key
        var from: String
        var isLive: Bool
    }
    private let store: Store
    private let mac: Mac
    /// Finished transcripts wait while something is being recorded.
    private let mayCatchUp: () -> Bool
    /// Live ones first. Each list in order of time.
    private var spoken: [Work] = [], final: [Work] = []
    /// Recordings whose text still has to be looked through.
    private var queue: [String] = []
    private var lookingAt: String?
    private var running: (work: Work, job: UUID, task: Task<Void, Never>, since: Double)?
    /// What was translated for the recordings at hand.
    private var known: [String: [Translated.Key: String]] = [:]
    private var choices: [String: TranslationChoice] = [:]
    private struct Sentence: Hashable {
        var recording: String
        var key: Translated.Key
    }
    private var failures: [Sentence: Int] = [:]
    /// Pairs like "en>ru" that macOS has no language for. Asked again when the user changes something.
    private var unavailable: Set<String> = []
    /// After several failures in a row, something is wrong with more than one sentence.
    private var failedInRow = 0, restUntil = -Double.infinity
    private var askedAgainAt = 0.0, isAsking = false
    private var isRunning = false
    /// Live text that is over, but not yet translated to its end.
    private var ended: Set<String> = []
    private let disk = DispatchQueue(label: "aforesaid.translations", qos: .utility)
    /// A live sentence got its translation.
    var onLive: (_ recording: String, _ line: Int, _ original: String, LineTranslation) -> Void = { _, _, _, _ in }
    /// Nothing more comes for a transcript right now, so its copy for reading can be written.
    var onSettled: (_ recording: String) -> Void = { _ in }

    static let patience = 30.0, tries = 2, rest = 60.0
    static let missingLanguage =
        "macOS has not downloaded this language yet. Get it in System Settings > General > Language & Region > Translation Languages."

    init(store: Store, mac: Mac, mayCatchUp: @escaping () -> Bool) {
        self.store = store
        self.mac = mac
        self.mayCatchUp = mayCatchUp
    }

    /// Goes on with what an earlier run did not finish.
    func recover() throws {
        for m in try store.list() where m.state != .discarding && !queue.contains(m.id) {
            guard let choice = try? store.translationChoice(m.id), choice.complete != m.transcript?.revision ?? 0 else { continue }
            queue.append(m.id)
        }
    }

    // MARK: What is wanted

    func begin(_ id: String, to language: String?) {
        guard let language else { return }
        let choice = TranslationChoice(to: language)
        choices[id] = choice
        attempt(Log.translation, "Noting the language") { try store.save(choice, for: id) }
    }

    /// `at` is how far a recording is that still runs. Later sentences follow. A finished recording is translated as a whole.
    func choose(_ language: String?, for id: String, at time: Double?) throws {
        try startAfresh(id)
        var choice = try choices[id] ?? store.translationChoice(id) ?? TranslationChoice(to: nil)
        if let time { choice.change(to: language, from: time) } else { choice = TranslationChoice(to: language) }
        try store.save(choice, for: id)
        if time != nil {
            choices[id] = choice
        } else {
            // What was wanted before is looked at anew.
            forget(id)
            look(at: id)
        }
        run()
    }

    /// The user wants something, so whatever failed is tried again.
    private func startAfresh(_ id: String) throws {
        failures = failures.filter { $0.key.recording != id }
        failedInRow = 0
        restUntil = -Double.infinity
        guard !unavailable.isEmpty else { return }
        unavailable = []
        try recover()  // others wait for these languages too
    }

    /// Something was said, or is still being said.
    func said(_ part: LiveSegment, in id: String) {
        guard part.state == .done, let choice = choices[id] ?? (try? store.translationChoice(id)) else { return }
        choices[id] = choice  // it is gone if live text was switched off and on again
        // What was said before too is found when it is its turn.
        spoken += part.lines.compactMap { work($0, choice, id, isLive: true) }
        run()
    }

    /// For somebody who begins to follow.
    func live(_ text: LiveText, of id: String) -> [Int: LineTranslation] {
        choices[id].map { Store.match(text.doneLines, $0, known[id] ?? [:]).found } ?? [:]
    }

    /// There is a new text to go through.
    func look(at id: String) {
        if !queue.contains(id) { queue.append(id) }
        run()
    }

    /// The recording is over and nothing more is said. What is on the disk is enough from here on.
    func spokenEnd(_ id: String) {
        guard choices[id] != nil else { return }
        if spoken.contains(where: { $0.recording == id }) || running?.work.recording == id {
            ended.insert(id)
        } else {
            ended.remove(id)
            choices[id] = nil
            known[id] = nil
            look(at: id)
        }
    }

    func forget(_ id: String) {
        spoken.removeAll { $0.recording == id }
        final.removeAll { $0.recording == id }
        queue.removeAll { $0 == id }
        choices[id] = nil
        known[id] = nil
        failures = failures.filter { $0.key.recording != id }
        ended.remove(id)
        if running?.work.recording == id { drop() }
    }

    func isWorking(on id: String) -> Bool {
        running?.work.recording == id || lookingAt == id || queue.contains(id) || spoken.contains { $0.recording == id }
            || final.contains { $0.recording == id }
    }

    func problem(for id: String, _ all: RecordingTranslations) -> String? {
        guard all.left > 0 else { return nil }
        if unavailable.contains(where: { pair in all.to.map { pair.hasSuffix(">" + $0) } ?? true }) { return Self.missingLanguage }
        return isWorking(on: id) ? nil : "Some sentences could not be translated."
    }

    // MARK: Working

    private func work(_ line: Transcript.Line, _ choice: TranslationChoice, _ id: String, isLive: Bool) -> Work? {
        guard let to = choice.target(at: line.start), let from = Translating.source(of: line, to: to),
            !unavailable.contains(from + ">" + to),
            failures[.init(recording: id, key: .init(line.text, to: to)), default: 0] < Self.tries
        else { return nil }
        return Work(recording: id, line: line.id, key: .init(line.text, to: to), from: from, isLive: isLive)
    }

    func run() {
        // What is known already is done at once, and its end calls this again. A loop, because there can be thousands.
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        while running == nil, mac.clock() >= restUntil {
            if !spoken.isEmpty {
                start(spoken.removeFirst())
            } else if mayCatchUp(), !final.isEmpty {
                start(final.removeFirst())
            } else {
                if mayCatchUp() { lookThrough() }
                return
            }
        }
    }

    /// Compares one text with what is there. On another queue, because these files can be large.
    private func lookThrough() {
        guard lookingAt == nil, !queue.isEmpty else { return }
        let id = queue.removeFirst()
        lookingAt = id
        disk.async { [store, weak self] in
            let found = Result {
                () -> (choice: TranslationChoice, revision: Int, known: [Translated.Key: String], missing: [Transcript.Line])? in
                guard let choice = try store.translationChoice(id) else { return nil }
                let known = store.translated(id), text = try store.textToTranslate(id)
                return (choice, text.revision, known, Store.match(text.lines, choice, known).missing)
            }
            DispatchQueue.main.async { self?.found(found, id) }
        }
    }

    private func found(
        _ result: Result<
            (choice: TranslationChoice, revision: Int, known: [Translated.Key: String], missing: [Transcript.Line])?, any Error
        >,
        _ id: String
    ) {
        lookingAt = nil
        defer { run() }
        guard let (choice, revision, known, missing) = try? result.get(), let now = try? store.translationChoice(id) else {
            if choices[id] == nil { self.known[id] = nil }
            return
        }
        guard now.changes == choice.changes else { return queue.append(id) }  // changed while it was read
        self.known[id, default: [:]].merge(known) { a, _ in a }
        let work = missing.compactMap { self.work($0, choice, id, isLive: false) }
        final += work
        // Either all is there, or the rest cannot be had right now.
        guard work.isEmpty, choices[id] == nil else { return }  // or more can be said
        self.known[id] = nil
        guard now.complete != revision else { return }
        if missing.isEmpty {
            var done = now
            done.complete = revision
            attempt(Log.translation, "Noting that a text is translated") { try store.save(done, for: id) }
        }
        if revision > 0 { onSettled(id) }
    }

    private func start(_ work: Work) {
        // The same words failed meanwhile, at another place.
        if failures[.init(recording: work.recording, key: work.key), default: 0] >= Self.tries { return next(work.recording) }
        // The same words were said before.
        if let text = known[work.recording]?[work.key] { return arrived(text, work) }
        let job = UUID()
        let task = Task { [mac, weak self] in
            let result: Result<String, any Error>
            do { result = .success(try await mac.translate(work.key.text, work.from, work.key.to)) } catch { result = .failure(error) }
            let isThere = (try? result.get()) != nil ? true : await mac.canTranslate(work.from, work.key.to)
            self?.ended(result, isThere, job)
        }
        running = (work, job, task, mac.clock())
    }

    private func ended(_ result: Result<String, any Error>, _ languageIsThere: Bool, _ job: UUID) {
        guard let (work, current, _, _) = running, current == job else { return }
        running = nil
        switch result {
        case .success(let text) where !text.isEmpty:
            failedInRow = 0
            arrived(text.replacingOccurrences(of: "\n", with: " "), work)
        default: failed(work, languageIsThere)
        }
    }

    private func arrived(_ text: String, _ work: Work) {
        let id = work.recording
        if known[id]?[work.key] == nil {
            known[id, default: [:]][work.key] = text
            let line = Translated(text: work.key.text, to: work.key.to, result: text), file = store.translatedFile(id)
            disk.async { [weak self] in
                let isSaved = attempt(Log.translation, "Saving a translation") { try append(line, to: file) } != nil
                if !isSaved { DispatchQueue.main.async { self?.wasNotSaved(work) } }
            }
        }
        if work.isLive { onLive(id, work.line, work.key.text, LineTranslation(to: work.key.to, text: text)) }
        next(id)
    }

    /// Not tried again at once, which would only go on until there is room on the disk.
    private func wasNotSaved(_ work: Work) {
        known[work.recording]?[work.key] = nil
        failures[.init(recording: work.recording, key: work.key)] = Self.tries
    }

    private func failed(_ work: Work, _ languageIsThere: Bool) {
        if languageIsThere {
            let sentence = Sentence(recording: work.recording, key: work.key)
            failures[sentence, default: 0] += 1
            failedInRow += 1
            if failedInRow >= 3 { restUntil = mac.clock() + Self.rest }
            Log.translation.error("A sentence was not translated")
            if failures[sentence]! < Self.tries { if work.isLive { spoken.append(work) } else { final.append(work) } }
        } else {
            let pair = work.from + ">" + work.key.to
            Log.translation.error("A language is missing")
            unavailable.insert(pair)
            func isGone(_ w: Work) -> Bool { w.from + ">" + w.key.to == pair }
            let others = Set((spoken + final).filter(isGone).map(\.recording)).subtracting([work.recording])
            spoken.removeAll(where: isGone)
            final.removeAll(where: isGone)
            others.forEach(settle)
        }
        next(work.recording)
    }

    private func next(_ id: String) {
        settle(id)
        run()
    }

    private func settle(_ id: String) {
        if ended.contains(id) { spokenEnd(id) }
        // Everything that was found missing has been tried. Looking again tells whether it is complete.
        if choices[id] == nil, !final.contains(where: { $0.recording == id }), !queue.contains(id) { queue.append(id) }
    }

    /// Once a second.
    func tick() {
        if let r = running, mac.clock() - r.since > Self.patience {
            Log.translation.error("A translation is stuck")
            let work = r.work
            drop()
            failed(work, true)
        }
        if !unavailable.isEmpty, !isAsking, mac.clock() - askedAgainAt > Self.rest { askAgain() }
        run()
    }

    /// The user may have downloaded the language in the meantime.
    private func askAgain() {
        askedAgainAt = mac.clock()
        isAsking = true
        Task { [mac, pairs = unavailable, weak self] in
            defer { self?.isAsking = false }
            for pair in pairs {
                let languages = pair.split(separator: ">").map(String.init)
                guard await mac.canTranslate(languages[0], languages[1]), let self, unavailable.remove(pair) != nil else { continue }
                attempt(Log.translation, "Looking for texts to translate") { try self.recover() }
                store.changed()  // so that a page looks again
                run()
            }
        }
    }

    private func drop() {
        running?.task.cancel()
        running = nil
    }
}

/// One line at a time. The file is opened each time, so that a deleted recording does not come back.
private func append(_ line: Translated, to url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else { return }
    let file = open(url.path, O_RDWR | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard file >= 0 else { throw StorageError("\(url.lastPathComponent) could not be opened: \(String(cString: strerror(errno)))") }
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    // A crash can leave half a line, which must not spoil the next one.
    let size = try handle.seekToEnd()
    if size > 0 {
        try handle.seek(toOffset: size - 1)
        if try handle.read(upToCount: 1) != Data("\n".utf8) { try handle.write(contentsOf: Data("\n".utf8)) }
    }
    try handle.write(contentsOf: JSON.line(line))
}
