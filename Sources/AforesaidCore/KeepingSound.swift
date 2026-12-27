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
    /// When the sound may go. Nil if it stays.
    public var originalsGoAt: Date?
    public var mergedGoesAt: Date?
    /// Sound is only deleted once there is a complete transcript with words.
    public var hasGoodTranscript: Bool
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
    private func sound(_ id: String, _ kind: SoundKind) throws -> [URL] {
        let originals = try originalNames(id)
        return try FileManager.default.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: [.isRegularFileKey]).filter {
            let name = $0.lastPathComponent
            guard originals.contains(name) || kind == .all && [Self.mergedFile, Self.oldMergedFile].contains(name) else { return false }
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

    /// Whether a deletion was begun but not finished. Sound that the user put back later is not that.
    public func unfinishedDeletion(_ m: Recording) -> SoundKind? {
        guard m.deletingAudio == true, hasGoodTranscript(m) else { return nil }
        return m.audioDeletedAt != nil ? .all : m.originalsDeletedAt != nil ? .originals : nil
    }

    /// Notes it first, so that the rest is finished later if this is interrupted.
    /// Before `originals`, the caller makes sure that the merged file is whole.
    public func deleteSound(_ id: String, _ kind: SoundKind, at now: Date) throws {
        var m = try find(id)
        guard hasGoodTranscript(m) else { throw StorageError("The sound of \(id) is kept, because its transcript is not good enough.") }
        let files = try sound(m.id, kind)
        if unfinishedDeletion(m) != kind {
            if kind == .all { m.audioDeletedAt = now }
            if m.originalsDeletedAt == nil { m.originalsDeletedAt = now }
            m.deletingAudio = true
            try save(m)
        }
        for file in files { try FileManager.default.removeItem(at: file) }
        m.deletingAudio = nil
        try save(m)
    }

    /// Looks at every file and reads the transcript, so not on the main thread of the app.
    public func files(_ id: String, _ keeping: Keeping) throws -> RecordingFiles {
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
        let goes = m.soundGoes(keeping)
        return RecordingFiles(
            folder: folder(m.id).path, files: files, originalsGoAt: goes.originals, mergedGoesAt: goes.merged,
            hasGoodTranscript: hasGoodTranscript(m))
    }
}
