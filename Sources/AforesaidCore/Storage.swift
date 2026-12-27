import Foundation
import Synchronization

/// One recorded call or conversation, with its audio and transcripts.
public struct Recording: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case recording, recorded
        /// The app stopped before the recording was closed. The audio up to that point is kept.
        case interrupted
        /// The user wants it gone. A crash before that is done must not bring it back.
        case discarding
    }

    /// How far the transcript is.
    public struct Processing: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable {
            case queued, running, done, failed, cancelled
            public var text: String {
                switch self {
                case .queued: "waiting"
                case .running: "being made"
                case .done: "ready"
                case .failed: "failed"
                case .cancelled: "cancelled"
                }
            }
        }
        public var state: State
        /// The newest finished transcript. It stays readable while another one is being made.
        public var revision: Int?
        public var job: String?
        public var problem: String?
        public var failures: Int?
        public init(state: State, revision: Int? = nil) {
            self.state = state
            self.revision = revision
        }
    }

    public var version = 1
    public var id: String
    public var title: String
    public var app: String
    public var startedAt: Date
    public var endedAt: Date?
    public var timeZone: String
    public var state: State
    public var startedBy: String
    public var stoppedBecause: String?
    /// True once real sound was recorded on that track.
    public var heardMic = false
    public var heardRemote = false
    public var warnings: [String] = []
    /// Recording stopped or lost sound because of an error, so something is missing.
    public var incomplete: Bool?
    /// The names of the apps that were recorded besides the microphone.
    public var sources: [String]?
    public var transcript: Processing?
    /// Set before the sound is deleted. The transcript stays.
    public var audioDeletedAt: Date?
    /// True until all of its files are gone.
    public var deletingAudio: Bool?

    public var seconds: Double? { endedAt.map { $0.timeIntervalSince(startedAt) } }
}

public struct StorageError: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum JSON {
    /// One value on one line, for files and streams that grow.
    public static func line(_ value: some Encodable) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(value) + Data("\n".utf8)
    }

    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        // With fractions, so that two recordings in one second keep their order.
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }
    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer(), text = try c.decode(String.self)
            if let date = (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(text, strategy: .iso8601))
            {
                return date
            }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "\(text) is not a date")
        }
        return d
    }
}

/// Everything on disk. Files are the source of truth, and only the agent writes.
public struct Store: Sendable {
    private final class Counter: Sendable { let value = Atomic(0) }
    private let counter = Counter()
    /// Grows with every change to a recording, so that a page knows when to fetch the list again.
    public var changes: Int { counter.value.load(ordering: .relaxed) }
    private func changed() { counter.value.add(1, ordering: .relaxed) }

    public let root: URL
    public var recordings: URL { root.appendingPathComponent("recordings", isDirectory: true) }
    public var settingsFile: URL { root.appendingPathComponent("settings.json") }
    /// How often each recording was found due, see `OldSound`.
    public var dueFile: URL { root.appendingPathComponent("old-sound.json") }
    public var agentFile: URL { root.appendingPathComponent("agent.json") }
    public var lockFile: URL { root.appendingPathComponent("agent.lock") }

    public var models: URL { root.appendingPathComponent("models", isDirectory: true) }
    /// Unfinished results. Emptied at every start.
    public var work: URL { root.appendingPathComponent("work", isDirectory: true) }

    public init(root: URL) { self.root = root }

    /// `AFORESAID_HOME` moves everything, which keeps tests away from real recordings.
    public static var standard: Store {
        if let path = ProcessInfo.processInfo.environment["AFORESAID_HOME"], !path.isEmpty {
            return Store(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        return Store(
            root: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Aforesaid", isDirectory: true))
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(
            at: recordings, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
    }

    /// Writes a complete file or nothing, readable only by the user.
    public func write(_ value: some Encodable, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        let data = try JSON.encoder.encode(value)
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw StorageError("Could not write \(url.path). Is the disk full?") }
        guard rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw StorageError("Could not replace \(url.path)")
        }
    }

    /// A damaged settings file is an error, not a silent return to "record everything".
    public func loadSettings() throws -> Settings {
        // With recordings but without a choice, the choice was lost. Then their sound is kept until the user chooses again.
        let isNew = ((try? FileManager.default.contentsOfDirectory(atPath: recordings.path)) ?? []).allSatisfy { $0.hasPrefix(".") }
        var settings = Settings()
        guard FileManager.default.fileExists(atPath: settingsFile.path) else {
            if !isNew { settings.keepAudioDays = 0 }
            return settings
        }
        do {
            struct Choice: Decodable { var keepAudioDays: Int? }
            let data = try Data(contentsOf: settingsFile)
            settings = try JSON.decoder.decode(Settings.self, from: data)
            let choice = try JSON.decoder.decode(Choice.self, from: data).keepAudioDays
            if choice.map({ !Settings.keepAudioRange.contains($0) }) ?? !isNew { settings.keepAudioDays = 0 }
            return settings
        } catch {
            throw StorageError("\(settingsFile.path) cannot be read. Fix or remove it.")
        }
    }

    public func folder(_ id: String) -> URL { recordings.appendingPathComponent(id, isDirectory: true) }

    public func save(_ recording: Recording) throws {
        try write(recording, to: folder(recording.id).appendingPathComponent("recording.json"))
        changed()
    }

    /// Creates the folder and `recording.json` before any audio exists, so a crash never leaves audio nothing can find.
    public func create(title: String, app: String, startedBy: String, at now: Date, timeZone: TimeZone = .current) throws -> Recording {
        try prepare()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = timeZone
        stamp.dateFormat = "yyyy-MM-dd_HHmmss"
        let slug = title.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        let base = stamp.string(from: now) + (slug.isEmpty ? "" : "_" + slug)
        for _ in 1...20 {
            // The random part keeps an ID from ever being used twice, so an old command cannot hit a new recording.
            let id = base + "_" + String(format: "%06x", UInt32.random(in: 0..<0x1000000))
            guard mkdir(folder(id).path, 0o700) == 0 else {
                if errno == EEXIST { continue }
                throw StorageError("Could not create \(folder(id).path): \(String(cString: strerror(errno)))")
            }
            let recording = Recording(
                id: id, title: title, app: app, startedAt: now, timeZone: timeZone.identifier,
                state: .recording, startedBy: startedBy)
            try save(recording)
            return recording
        }
        throw StorageError("Could not find a free name for \(base)")
    }

    /// Newest first.
    public func list() throws -> [Recording] { try all().filter { $0.state != .discarding } }

    private func all() throws -> [Recording] {
        guard FileManager.default.fileExists(atPath: recordings.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: recordings.path)
            .filter { !$0.hasPrefix(".") }.compactMap { try? load($0) }.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
    }

    /// Folders whose `recording.json` is missing, damaged or from another recording.
    public func unreadable() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: recordings.path)) ?? [])
            .filter { !$0.hasPrefix(".") && (try? load($0)) == nil }.sorted()
    }

    private func load(_ id: String) throws -> Recording {
        let recording = try JSON.decoder.decode(Recording.self, from: Data(contentsOf: folder(id).appendingPathComponent("recording.json")))
        // A file copied from another recording must never point an action at that other recording.
        guard recording.id == id else { throw StorageError("\(id)/recording.json belongs to \(recording.id).") }
        return recording
    }

    /// Accepts an exact ID, `latest`, or `current`. Never a path, so a request cannot leave the recordings folder.
    public func find(_ name: String) throws -> Recording {
        switch name {
        case "latest":
            guard let first = try list().first else { throw StorageError("There are no recordings yet.") }
            return first
        case "current":
            guard let now = try list().first(where: { $0.state == .recording }) else {
                throw StorageError("Nothing is being recorded.")
            }
            return now
        default:
            let missing = StorageError("There is no recording called \(name).")
            guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), FileManager.default.fileExists(atPath: folder(name).path)
            else { throw missing }
            let found: Recording
            do { found = try load(name) } catch {
                throw StorageError("\(name) cannot be read, its recording.json is missing or damaged. Its audio was not touched.")
            }
            guard found.state != .discarding else { throw missing }
            return found
        }
    }

    /// Needs an exact ID: `latest` could mean another recording by the time it is carried out.
    public func delete(_ id: String) throws {
        guard id != "latest", id != "current" else { throw StorageError("Deleting needs an exact recording ID.") }
        let recording = try find(id)
        guard recording.state != .recording else {
            throw StorageError("\(recording.id) is still being recorded. Stop or discard it first.")
        }
        try remove(recording.id)
    }

    /// Moves the folder away first. If the rest is interrupted, it is finished at the next start.
    public func remove(_ id: String) throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let gone = work.appendingPathComponent("deleted-" + UUID().uuidString)
        guard rename(folder(id).path, gone.path) == 0 else {
            throw StorageError("\(id) could not be deleted: \(String(cString: strerror(errno)))")
        }
        changed()
        try FileManager.default.removeItem(at: gone)
    }

    // MARK: Sound

    /// The files the recorder wrote, by its own log, and the copy for listening. Anything else in the folder belongs to the user.
    private func soundFiles(_ id: String) throws -> [URL] {
        struct Entry: Decodable {
            var type: String
            var file: String?
        }
        let log = try Data(contentsOf: folder(id).appendingPathComponent("timing.jsonl"))
        let names = log.split(separator: 0x0A).compactMap { try? JSON.decoder.decode(Entry.self, from: $0) }
            .filter { $0.type == "file" }.compactMap(\.file).filter { $0.wholeMatch(of: /(mic|remote)-[0-9]{2,}\.caf/) != nil }
        return try FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: [.isRegularFileKey]).filter {
            guard $0.lastPathComponent == "playback.m4a" || names.contains($0.lastPathComponent) else { return false }
            return try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
    }

    /// The sound may only go if this very transcript can be read, is complete and has words. Otherwise the sound is all there is.
    private func hasGoodTranscript(_ m: Recording) -> Bool {
        guard m.state == .recorded || m.state == .interrupted, m.transcript?.state == .done, let revision = m.transcript?.revision,
            let t = try? transcript(m.id, revision)
        else { return false }
        return !t.partial && !t.lines.isEmpty
    }

    /// Whether the sound is old enough to go. One look is not enough to delete it, see `OldSound`.
    public func soundIsDue(_ m: Recording, days: Int, at now: Date) -> Bool {
        guard days > 0, m.audioDeletedAt == nil, let end = m.endedAt, end >= m.startedAt,
            now.timeIntervalSince(end) >= Double(days) * 86400
        else { return false }
        return hasGoodTranscript(m)
    }

    /// Whether a deletion was begun but not finished. Sound that the user put back later is not that.
    public func isDeletingSound(_ m: Recording) -> Bool { m.deletingAudio == true && hasGoodTranscript(m) }

    /// Notes it first, so that the rest is finished later if this is interrupted.
    public func deleteSound(_ id: String, at now: Date) throws {
        var m = try find(id)
        guard hasGoodTranscript(m) else { throw StorageError("The sound of \(id) is kept, because its transcript is not good enough.") }
        let files = try soundFiles(m.id)
        if m.audioDeletedAt == nil {
            m.audioDeletedAt = now
            m.deletingAudio = true
            try save(m)
        }
        for file in files { try FileManager.default.removeItem(at: file) }
        m.deletingAudio = nil
        try save(m)
    }

    // MARK: Transcripts

    private func transcriptFolder(_ id: String) -> URL { folder(id).appendingPathComponent("transcripts", isDirectory: true) }

    /// Numbers of the finished transcripts, oldest first.
    public func transcripts(_ id: String) -> [Int] {
        ((try? FileManager.default.contentsOfDirectory(atPath: transcriptFolder(id).path)) ?? [])
            .filter { $0.hasSuffix(".json") }.compactMap { Int($0.dropLast(5)) }.sorted()
    }

    public func transcript(_ id: String, _ revision: Int) throws -> Transcript {
        let t = try JSON.decoder.decode(
            Transcript.self, from: Data(contentsOf: transcriptFolder(id).appendingPathComponent("\(revision).json")))
        guard t.isSound, t.recording == id, t.revision == revision else {
            throw StorageError("Transcript \(revision) of \(id) is damaged or from another recording.")
        }
        return t
    }

    /// Checks a result and moves it to its final place. Never replaces an existing transcript.
    public func publish(_ result: URL, recording id: String, job: String) throws -> Transcript {
        let m = try find(id)
        guard m.transcript?.state == .running, m.transcript?.job == job else {
            throw StorageError("This transcript of \(id) is no longer wanted.")
        }
        let t: Transcript
        do { t = try JSON.decoder.decode(Transcript.self, from: Data(contentsOf: result)) } catch {
            throw StorageError("The result of the transcription program could not be read: \(error.localizedDescription)")
        }
        guard t.isSound, t.recording == id, t.job == job, t.revision == (transcripts(id).last ?? 0) + 1
        else { throw StorageError("The transcription program gave an invalid result.") }
        try FileManager.default.createDirectory(
            at: transcriptFolder(id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(result.path, 0o600)
        guard renamex_np(result.path, transcriptFolder(id).appendingPathComponent("\(t.revision).json").path, UInt32(RENAME_EXCL)) == 0
        else { throw StorageError("The transcript could not be saved: \(String(cString: strerror(errno)))") }
        return t
    }

    /// `transcript.md` is only for reading. It can always be made again, so failing to write it never spoils a transcript.
    @discardableResult
    public func writeCopy(_ t: Transcript, of m: Recording) throws -> URL {
        let url = folder(m.id).appendingPathComponent("transcript.md")
        try Data(t.markdown(m).utf8).write(to: url, options: .atomic)
        chmod(url.path, 0o600)
        return url
    }

    /// Live text is kept beside the transcripts and never counts as one.
    public func liveFile(_ id: String) -> URL { folder(id).appendingPathComponent("live.jsonl") }

    /// Empty if there is none. A line that a crash cut off is left out.
    public func liveText(_ id: String) -> LiveText {
        var text = LiveText()
        for line in ((try? Data(contentsOf: liveFile(id))) ?? Data()).split(separator: 0x0A) {
            if let part = try? JSON.decoder.decode(LiveSegment.self, from: line), part.isSound { text.add(part) }
        }
        return text
    }

    /// Only looks whether the files are there. The engine checks their contents when it loads them.
    public var hasModels: Bool {
        ModelFile.all.allSatisfy { $0.isPresent(in: models) }
    }

    /// Marks recordings that a crash left open. Returns them. `transcribe` queues them in the same step, so that a second
    /// crash cannot lose that.
    public func recover(transcribe: Bool = false) throws -> [Recording] {
        for m in try all() where m.state == .discarding { try remove(m.id) }
        return try list().filter { $0.state == .recording }.map { open in
            var m = open
            m.state = .interrupted
            m.incomplete = true
            if transcribe { m.transcript = .init(state: .queued) }
            m.stoppedBecause = "Aforesaid stopped unexpectedly"
            let files =
                (try? FileManager.default.contentsOfDirectory(at: folder(m.id), includingPropertiesForKeys: [.contentModificationDateKey]))
                ?? []
            m.endedAt =
                files.filter { ["caf", "jsonl"].contains($0.pathExtension) }
                .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? m.startedAt
            try save(m)
            return m
        }
    }
}

/// Appends one JSON object per line. Used from several threads.
public final class LineLog: Sendable {
    private struct State {
        var handle: FileHandle
        var broken: String?
    }
    private let state: Mutex<State>

    /// The first line that could not be written. Without this file, the audio cannot be placed in time.
    public var failure: String? { state.withLock { $0.broken } }

    public init(_ url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw StorageError("Could not create \(url.path)") }
        state = Mutex(State(handle: try FileHandle(forWritingTo: url)))
    }

    public func write(_ type: String, _ fields: [String: Any] = [:]) {
        var line = fields
        line["type"] = type
        // Checked first, because a value such as "not a number" would end the app.
        let bytes: Data? =
            JSONSerialization.isValidJSONObject(line)
            ? try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8) : nil
        state.withLock {
            guard $0.broken == nil else { return }
            guard let bytes else {
                $0.broken = "A line about \(type) has an impossible value."
                return
            }
            do { try $0.handle.write(contentsOf: bytes) } catch { $0.broken = error.localizedDescription }
        }
    }
}
