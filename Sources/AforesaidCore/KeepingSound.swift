import Foundation

/// Days until sound is deleted. 0 keeps it for good. The merged file never goes before the originals, because it is made from them.
public struct Keeping: Codable, Equatable, Sendable {
    public var originals: Int
    public var merged: Int
    public init(originals: Int, merged: Int) {
        self.originals = originals
        self.merged = merged
    }
    public static let forGood = Keeping(originals: 0, merged: 0)
    public static let range = 0...3650
    public var isValid: Bool { Self.range.contains(originals) && Self.range.contains(merged) }
}

public enum SoundKind: String, Codable, Sendable {
    /// The two tracks as they were recorded.
    case originals
    /// Also the merged file, so nothing is left to listen to.
    case all
}

/// The files of one recording, for people who want to know.
public struct RecordingFiles: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case original, merged, text, other }
        public var name: String
        public var kind: Kind
        public var bytes: Int
    }
    public var folder: String
    public var files: [File]
    public var originals: SoundPlan
    public var merged: SoundPlan
}

/// What happens to one kind of sound.
public struct SoundPlan: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// The time only counts from the end of the recording.
        case recording
        /// Kept for good, by hand or by the setting.
        case kept
        /// The merged file is not kept itself, but the originals are.
        case withOriginals
        /// There is no complete transcript with words, so the sound is all there is.
        case needsTranscript
        /// Stays until `at`.
        case until
        /// Old enough. It goes once that was found often enough and the merged file was compared with the originals.
        case due
        case deleting
        case deleted
    }
    public var state: State
    public var at: Date?
    public init(_ state: State, _ at: Date? = nil) {
        self.state = state
        self.at = at
    }
}

/// Which files there were at one moment. Another one means that something was replaced, changed, added or removed.
public struct SoundFingerprint: Equatable, Sendable {
    struct File: Equatable, Sendable {
        var device: Int32
        var number: UInt64
        var bytes: Int64
        var seconds: Int
        var nanoseconds: Int
    }
    let files: [String: File]
}

extension Recording {
    /// When each kind of sound has been kept long enough. Nil if it is kept for good.
    public func soundGoes(_ keeping: Keeping) -> (originals: Date?, merged: Date?) {
        guard let end = endedAt, end >= startedAt else { return (nil, nil) }
        func after(_ days: Int, _ keep: Bool?) -> Date? {
            days > 0 && keep != true ? end.addingTimeInterval(Double(days) * 86400) : nil
        }
        let originals = after(keeping.originals, keepOriginals)
        guard let merged = after(keeping.merged, keepMerged) else { return (originals, nil) }
        if originalsGone != nil { return (originals, merged) }
        return (originals, originals.map { max($0, merged) })
    }
}

extension Store {
    public static let mergedFile = "merged.m4a"
    /// Its name before there were two periods. It had both voices in one channel.
    public static let oldMergedFile = "playback.m4a"

    /// The files the recorder wrote, by its own log, and the merged file. Anything else in the folder belongs to the user.
    /// The old merged file goes with the originals, because by then the new one was compared with them.
    /// Without `originals` because they were deleted before: then they were put back by the user.
    private func sound(_ id: String, _ kind: SoundKind, originals withOriginals: Bool = true) throws -> [URL] {
        let originals = withOriginals ? try originalNames(id) : []
        return try FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: [.isRegularFileKey]).filter {
            let name = $0.lastPathComponent
            guard originals.contains(name) || name == Self.oldMergedFile || kind == .all && name == Self.mergedFile else { return false }
            return try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
    }

    private func originalNames(_ id: String) throws -> Set<String> {
        struct Entry: Decodable {
            var type: String
            var file: String?
        }
        let log = try Data(contentsOf: folder(id).appendingPathComponent("timing.jsonl"))
        return Set(
            log.split(separator: 0x0A).compactMap { try? JSON.decoder.decode(Entry.self, from: $0) }
                .filter { $0.type == "file" }.compactMap(\.file).filter { $0.wholeMatch(of: /(mic|remote)-[0-9]{2,}\.caf/) != nil })
    }

    /// The sound may only go if this very transcript can be read, is complete and has words. Otherwise the sound is all there is.
    private func hasGoodTranscript(_ m: Recording) -> Bool {
        guard m.state == .recorded || m.state == .interrupted, m.transcript?.state == .done, let revision = m.transcript?.revision,
            let t = try? transcript(m.id, revision)
        else { return false }
        return !t.partial && !t.lines.isEmpty
    }

    /// Which sound is old enough to go. One look is not enough to delete it, see `OldSound`.
    public func dueSound(_ m: Recording, _ keeping: Keeping, at now: Date) -> SoundKind? {
        guard keeping.isValid, m.audioDeletedAt == nil else { return nil }
        let goes = m.soundGoes(keeping), kind: SoundKind
        if let merged = goes.merged, merged <= now {
            kind = .all
        } else if m.originalsGone == nil, let originals = goes.originals, originals <= now {
            kind = .originals
        } else {
            return nil
        }
        return hasGoodTranscript(m) ? kind : nil
    }

    public func fingerprint(_ id: String) throws -> SoundFingerprint {
        var files: [String: SoundFingerprint.File] = [:]
        for name in try sound(id, .all).map(\.lastPathComponent) + ["timing.jsonl"] {
            var s = stat()
            guard lstat(folder(id).appendingPathComponent(name).path, &s) == 0 else { throw StorageError("\(name) cannot be read.") }
            files[name] = .init(
                device: s.st_dev, number: s.st_ino, bytes: s.st_size, seconds: s.st_mtimespec.tv_sec, nanoseconds: s.st_mtimespec.tv_nsec)
        }
        return SoundFingerprint(files: files)
    }

    /// All files or none. They are moved away in one go, so that hardly anything can come in between. If that fails, they are moved back.
    /// Before `originals`, the caller makes sure that the merged file can stand in for them.
    public func deleteSound(_ id: String, _ kind: SoundKind, at now: Date) throws {
        let before = try find(id)
        guard hasGoodTranscript(before) else {
            throw StorageError("The sound of \(id) is kept, because its transcript is not good enough.")
        }
        let files = try sound(before.id, kind, originals: before.originalsGone == nil),
            bin = work.appendingPathComponent("deleted-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var m = before
        if kind == .all { m.audioDeletedAt = now }
        if m.originalsDeletedAt == nil { m.originalsDeletedAt = now }
        m.deletingAudio = true
        try save(m)
        var moved: [URL] = []
        do {
            for file in files {
                try FileManager.default.moveItem(at: file, to: bin.appendingPathComponent(file.lastPathComponent))
                moved.append(file)
            }
        } catch {
            for file in moved { try FileManager.default.moveItem(at: bin.appendingPathComponent(file.lastPathComponent), to: file) }
            try save(before)
            throw error
        }
        m.deletingAudio = nil
        try save(m)
        try FileManager.default.removeItem(at: bin)
    }

    /// After a crash in the middle of `deleteSound`. If nothing is missing yet, it is as if the deletion had never begun. Otherwise the rest
    /// goes too, unless the user wants to keep it by now.
    public func settleDeletion(_ id: String, _ keeping: Keeping, at now: Date) throws {
        var m = try find(id)
        guard m.deletingAudio == true else { return }
        let kind: SoundKind = m.audioDeletedAt != nil ? .all : .originals,
            hadOriginals = m.originalsDeletedAt == m.audioDeletedAt || kind == .originals
        let here = try sound(m.id, kind, originals: hadOriginals), names = Set(here.map(\.lastPathComponent))
        var before = m
        before.deletingAudio = nil
        before.audioDeletedAt = nil
        if hadOriginals { before.originalsDeletedAt = nil }
        let expected = (hadOriginals ? try originalNames(m.id) : []).union(kind == .all ? [Self.mergedFile] : [])
        if expected.isSubset(of: names) { return try save(before) }
        if let due = dueSound(before, keeping, at: now), due == kind || due == .all {
            for file in here { try FileManager.default.removeItem(at: file) }
        }
        m.deletingAudio = nil
        // What the user wants to keep can still be heard.
        if kind == .all, FileManager.default.fileExists(atPath: folder(m.id).appendingPathComponent(Self.mergedFile).path) {
            m.audioDeletedAt = nil
        }
        try save(m)
    }

    /// The transcript for reading. It can always be made again, and only shows the newest finished transcript under the current title.
    public func refreshCopy(_ id: String) throws {
        let m = try find(id)
        guard let revision = m.transcript?.revision else { return }
        try writeCopy(transcript(m.id, revision), of: m)
    }

    /// Looks at every file and reads the transcript, so not on the main thread of the app.
    public func files(_ id: String, _ keeping: Keeping, at now: Date) throws -> RecordingFiles {
        let m = try find(id), originals = (try? originalNames(m.id)) ?? []
        let files = try FileManager.default.subpathsOfDirectory(atPath: folder(m.id).path).sorted().compactMap {
            name -> RecordingFiles.File? in
            let url = folder(m.id).appendingPathComponent(name)
            guard !url.lastPathComponent.hasPrefix("."), let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                v.isRegularFile == true
            else { return nil }
            let kind: RecordingFiles.File.Kind =
                originals.contains(name)
                ? .original
                : [Self.mergedFile, Self.oldMergedFile].contains(name)
                    ? .merged
                    : ["json", "jsonl", "md"].contains(url.pathExtension) ? .text : .other
            return .init(name: name, kind: kind, bytes: v.fileSize ?? 0)
        }
        return RecordingFiles(
            folder: folder(m.id).path, files: files, originals: plan(m, .originals, keeping, now), merged: plan(m, .all, keeping, now))
    }

    private func plan(_ m: Recording, _ kind: SoundKind, _ keeping: Keeping, _ now: Date) -> SoundPlan {
        if let gone = kind == .all ? m.audioDeletedAt : m.originalsGone {
            return .init(m.deletingAudio == true ? .deleting : .deleted, gone)
        }
        if m.state == .recording { return .init(.recording) }
        let goes = m.soundGoes(keeping)
        guard let at = kind == .all ? goes.merged : goes.originals else {
            let alone = kind == .all && m.originalsGone == nil && m.keepMerged != true && keeping.merged > 0
            return .init(alone ? .withOriginals : .kept)
        }
        return hasGoodTranscript(m) ? .init(at <= now ? .due : .until, at) : .init(.needsTranscript)
    }
}
