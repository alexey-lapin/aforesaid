import Foundation

/// Any folder with copies of the model files, for a computer that cannot download them. Files are known by their size here and by
/// their checksum before they are used, so neither names nor subfolders matter.
public struct ModelFolder: Sendable {
    private var places: [Int: [URL]] = [:]

    public init(_ folder: URL) throws {
        _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)  // says why it cannot be read, the search below does not
        let sizes = Set(ModelSet.all.flatMap(\.files).map(\.bytes))
        var seen = 0
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let url = all?.nextObject() as? URL {
            seen += 1
            guard seen <= 100_000 else { throw StorageError("This folder has too much in it. Choose the one with the models.") }
            let file = url.resolvingSymlinksInPath()  // Hugging Face's own tools leave links
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, let size = values?.fileSize, sizes.contains(size) else { continue }
            places[size, default: []].append(file)
        }
    }

    /// What could be this file, by its size.
    public func candidates(for file: ModelFile) -> [URL] { places[file.bytes] ?? [] }

    public struct Found: Sendable {
        /// Every file is here or in place already.
        public var complete: [ModelSet] = []
        /// Why the others cannot be added, by ID.
        public var leftOut: [String: String] = [:]
    }

    /// Reads every file that could belong to a model, because small files of different models have the same size.
    public func sets(for models: URL, hash: (URL) throws -> String) throws -> Found {
        var known: [URL: String] = [:]
        func has(_ file: ModelFile) -> Bool {
            candidates(for: file).contains { url in
                let digest = known[url] ?? (try? hash(url)) ?? ""  // an unreadable one is as good as none
                known[url] = digest
                return digest == file.sha256
            }
        }
        var found = Found()
        for set in ModelSet.all {
            let missing = set.files.filter { !has($0) }
            if missing.count == set.files.count { continue }
            // Also what is in place already, because a damaged file there would need this one.
            if let gone = missing.first(where: { !set.isPresent($0, in: models) || (try? hash(set.place($0, in: models))) != $0.sha256 }) {
                found.leftOut[set.id] = "\(set.name) is not complete in the folder: \(gone.path) is missing or damaged."
            } else {
                found.complete.append(set)
            }
        }
        guard !found.complete.isEmpty else {
            throw StorageError(found.leftOut.values.min() ?? "There are no models for Aforesaid in this folder.")
        }
        return found
    }
}
