import Foundation

/// What takes up space, and where it is.
public struct StorageUse: Codable, Equatable, Sendable {
    public struct Model: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable { case installed, incomplete, missing }
        public var id: String
        public var name: String
        public var purpose: String
        public var state: State
        /// On disk now.
        public var bytes: Int
        /// When complete.
        public var fullBytes: Int
        /// What a download would still have to get.
        public var missingBytes: Int
        /// Only installed when the user asks for it.
        public var isOptional: Bool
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

extension Store {
    /// Looks at every file, so not on the main thread of the app.
    public func use() -> StorageUse {
        let found = ModelSet.all.map { set in
            // A file that is there but too short counts too, so that a broken download shows as incomplete.
            let bytes = set.files.reduce(0) { $0 + (Self.size(set.place($1, in: models)) ?? 0) }
            return StorageUse.Model(
                id: set.id, name: set.name, purpose: set.purpose,
                state: set.isInstalled(in: models) ? .installed : bytes == 0 ? .missing : .incomplete, bytes: bytes, fullBytes: set.bytes,
                missingBytes: set.missingBytes(in: models),
                isOptional: set.isOptional)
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
