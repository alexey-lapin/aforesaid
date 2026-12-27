import Foundation

/// What takes up space, and where it is.
public struct StorageUse: Codable, Equatable, Sendable {
    public struct Model: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable { case installed, incomplete, missing }
        public var name: String
        public var purpose: String
        public var state: State
        /// On disk now.
        public var bytes: Int
        /// When complete.
        public var fullBytes: Int
    }
    public var models: [Model]
    public var modelsFolder: String
    public var recordings: Int
    /// Original sound and the copies for listening.
    public var soundBytes: Int
    /// Transcripts and notes.
    public var textBytes: Int
    public var recordingsFolder: String
    public var freeBytes: Int
}

extension ModelFile {
    /// Of everything together, as text.
    public static let size = (all + liveSpeakers + voices).reduce(0) { $0 + $1.bytes }.formatted(.byteCount(style: .file))
}

extension Store {
    /// Looks at every file, so not on the main thread of the app.
    public func use() -> StorageUse {
        let parts = [
            (name: "GigaAM v4", purpose: "Speech to text", files: ModelFile.all.filter { $0.path.hasPrefix(ModelFile.speechFolder) }),
            (name: "Nemotron 3", purpose: "Who is speaking", files: ModelFile.all.filter { $0.path.hasPrefix(ModelFile.speakerFolder) }),
            (name: "Nemotron 3 fast", purpose: "Who is speaking, live", files: ModelFile.liveSpeakers),
            (name: "WeSpeaker", purpose: "Suggesting names by voice", files: ModelFile.voices)
        ]
        let found = parts.map { part in
            let files = part.files, there = files.filter { $0.isPresent(in: models) }
            // A file that is there but too short counts too, so that a broken download shows as incomplete.
            let bytes = files.reduce(0) { $0 + (Self.size(models.appendingPathComponent($1.path)) ?? 0) }
            return StorageUse.Model(
                name: part.name, purpose: part.purpose,
                state: there.count == files.count ? .installed : bytes == 0 ? .missing : .incomplete, bytes: bytes,
                fullBytes: files.reduce(0) { $0 + $1.bytes })
        }
        var sound = 0, text = 0
        let all = FileManager.default.enumerator(at: recordings, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        for case let url as URL in all ?? .init() {
            if ["caf", "m4a"].contains(url.pathExtension) { sound += Self.size(url) ?? 0 } else { text += Self.size(url) ?? 0 }
        }
        let free = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        return StorageUse(
            models: found, modelsFolder: models.path, recordings: (try? list().count) ?? 0, soundBytes: sound, textBytes: text,
            recordingsFolder: recordings.path, freeBytes: Int(free ?? 0))
    }

    private static func size(_ url: URL) -> Int? {
        guard let v = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true
        else { return nil }
        return v.fileSize
    }
}
