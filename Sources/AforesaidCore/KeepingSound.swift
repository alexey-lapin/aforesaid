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

public enum SoundKind: String, Codable, CaseIterable, Sendable {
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
    /// Who wrote the newest transcript and why, in words.
    public var speech: String?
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
public struct SoundFingerprint: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        var number: UInt64
        var bytes: Int64
        var seconds: Int
        var nanoseconds: Int
        /// Set by macOS at every change, and nobody can set it back. Moving a file changes it too, so then it is nil.
        /// The disk's own number is left out, because it can be another one after a restart of the Mac.
        var changed: [Int]?
    }
    fileprivate(set) var files: [String: File]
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
        if originalsDeletedAt != nil { return (originals, merged) }
        return (originals, originals.map { max($0, merged) })
    }
}

extension Store {
    public static let mergedFile = "merged.m4a"

    /// The files the recorder wrote, by its own log, and the merged file. Anything else in the folder belongs to the user.
    /// Once the originals are gone, a file with one of their names was put back by the user.
    private func sound(_ m: Recording, _ kind: SoundKind) throws -> [String] {
        let originals = m.originalsDeletedAt == nil ? try originalNames(m.id) : []
        return try FileManager.default.contentsOfDirectory(at: folder(m.id), includingPropertiesForKeys: [.isRegularFileKey]).filter {
            guard originals.contains($0.lastPathComponent) || kind == .all && $0.lastPathComponent == Self.mergedFile else { return false }
            return try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }.map(\.lastPathComponent)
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
        isGood(m.transcript?.revision.flatMap { try? transcript(m.id, $0) }, for: m)
    }

    private func isGood(_ t: Transcript?, for m: Recording) -> Bool {
        guard m.state == .recorded || m.state == .interrupted, m.transcript?.state == .done, let t else { return false }
        return !t.partial && !t.lines.isEmpty
    }

    /// Which sound is old enough to go. One look is not enough to delete it, see `OldSound`.
    public func dueSound(_ m: Recording, _ keeping: Keeping, at now: Date) -> SoundKind? {
        guard keeping.isValid, m.audioDeletedAt == nil else { return nil }
        let goes = m.soundGoes(keeping), kind: SoundKind
        if let merged = goes.merged, merged <= now {
            kind = .all
        } else if m.originalsDeletedAt == nil, let originals = goes.originals, originals <= now {
            kind = .originals
        } else {
            return nil
        }
        return hasGoodTranscript(m) ? kind : nil
    }

    /// The files that would go, and the log that says what is in them.
    public func fingerprint(_ m: Recording, _ kind: SoundKind) throws -> SoundFingerprint {
        try fingerprint(Dictionary(uniqueKeysWithValues: (sound(m, kind) + ["timing.jsonl"]).map { ($0, folder(m.id)) }))
    }

    private func fingerprint(_ places: [String: URL]) throws -> SoundFingerprint {
        SoundFingerprint(
            files: try Dictionary(
                uniqueKeysWithValues: places.map { name, folder in
                    var s = stat()
                    guard lstat(folder.appendingPathComponent(name).path, &s) == 0 else { throw StorageError("\(name) cannot be read.") }
                    return (
                        name,
                        .init(
                            number: s.st_ino, bytes: s.st_size, seconds: s.st_mtimespec.tv_sec, nanoseconds: s.st_mtimespec.tv_nsec,
                            changed: [s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec])
                    )
                }))
    }

    /// Where the files wait until the deletion is certain. Inside the recording, so that it is always clear where they belong.
    private func bin(_ id: String, _ kind: SoundKind) -> URL { folder(id).appendingPathComponent(".deleting-\(kind.rawValue)") }

    public func hasUnfinishedDeletion(_ id: String) -> Bool {
        SoundKind.allCases.contains { FileManager.default.fileExists(atPath: bin(id, $0).path) }
    }

    /// All files or none. First they are moved aside, then `recording.json` says that they are gone, and only then are they deleted.
    /// `expected` are all sound files as they were when this was decided. Before `originals`, the caller makes sure that the merged file can
    /// stand in for them.
    public func deleteSound(_ id: String, _ kind: SoundKind, _ expected: SoundFingerprint, at now: Date) throws {
        var m = try find(id)
        guard hasGoodTranscript(m) else { throw StorageError("The sound of \(id) is kept, because its transcript is not good enough.") }
        guard try fingerprint(m, .all) == expected else { throw StorageError("The sound of \(id) has changed.") }
        let going = try sound(m, kind), bin = bin(m.id, kind)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            for name in going {
                try FileManager.default.moveItem(at: folder(m.id).appendingPathComponent(name), to: bin.appendingPathComponent(name))
            }
            let places = Dictionary(uniqueKeysWithValues: expected.files.keys.map { ($0, going.contains($0) ? bin : folder(m.id)) })
            var before = expected, after = try fingerprint(places)
            for name in going {
                before.files[name]?.changed = nil
                after.files[name]?.changed = nil
            }
            guard before == after else { throw StorageError("The sound of \(id) has changed.") }
            if kind == .all { m.audioDeletedAt = now }
            if m.originalsDeletedAt == nil { m.originalsDeletedAt = now }
            try save(m)
        } catch {
            try settleDeletion(m.id)
            throw error
        }
        try FileManager.default.removeItem(at: bin)
    }

    /// After a crash or an error in `deleteSound`. Unless `recording.json` already says that the files are gone, all of them are put back.
    public func settleDeletion(_ id: String) throws {
        let m = try find(id)
        for kind in SoundKind.allCases {
            let bin = bin(m.id, kind)
            guard FileManager.default.fileExists(atPath: bin.path) else { continue }
            if (kind == .all ? m.audioDeletedAt : m.originalsDeletedAt) == nil {
                for file in try FileManager.default.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil) {
                    let home = folder(m.id).appendingPathComponent(file.lastPathComponent)
                    // If there is a new file with this name, both stay.
                    let isTaken = FileManager.default.fileExists(atPath: home.path)
                    try FileManager.default.moveItem(
                        at: file, to: isTaken ? folder(m.id).appendingPathComponent("saved-" + file.lastPathComponent) : home)
                }
            }
            try FileManager.default.removeItem(at: bin)
        }
    }

    /// The transcript for reading. It can always be made again, and only shows the newest finished transcript under the current title.
    @discardableResult
    public func refreshCopy(_ id: String) throws -> URL {
        let m = try find(id)
        guard let revision = m.transcript?.revision else { throw StorageError("\(id) has no transcript.") }
        return try writeCopy(transcript(m.id, revision), of: m)
    }

    /// Missing, or from before the last change of the recording or of the names in it.
    public func hasOldCopy(_ m: Recording) -> Bool {
        func changed(_ name: String) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: folder(m.id).appendingPathComponent(name).path))?[.modificationDate] as? Date
        }
        guard m.transcript?.revision != nil, let recording = changed("recording.json") else { return false }
        guard let copy = changed("transcript.md") else { return true }
        if ["translation.json", "translations.jsonl"].compactMap(changed).contains(where: { copy < $0 }) { return true }
        return copy < recording || changed("people.json").map { copy < max($0, peopleChanged) } ?? false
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
                : name == Self.mergedFile
                    ? .merged
                    : ["json", "jsonl", "md"].contains(url.pathExtension) ? .text : .other
            return .init(name: name, kind: kind, bytes: v.fileSize ?? 0)
        }
        // Not worth hiding everything else for, if it cannot be read.
        let transcript = m.transcript?.revision.flatMap { try? self.transcript(m.id, $0) }, isGood = isGood(transcript, for: m)
        return RecordingFiles(
            folder: folder(m.id).path, files: files, originals: plan(m, .originals, keeping, now, isGood),
            merged: plan(m, .all, keeping, now, isGood), speech: transcript?.speech?.text)
    }

    private func plan(_ m: Recording, _ kind: SoundKind, _ keeping: Keeping, _ now: Date, _ hasGoodTranscript: Bool) -> SoundPlan {
        if let gone = kind == .all ? m.audioDeletedAt : m.originalsDeletedAt {
            return .init(.deleted, gone)
        }
        if m.state == .recording { return .init(.recording) }
        let goes = m.soundGoes(keeping)
        guard let at = kind == .all ? goes.merged : goes.originals else {
            let alone = kind == .all && m.originalsDeletedAt == nil && m.keepMerged != true && keeping.merged > 0
            return .init(alone ? .withOriginals : .kept)
        }
        return hasGoodTranscript ? .init(at <= now ? .due : .until, at) : .init(.needsTranscript)
    }
}
