import Foundation

/// Any folder with copies of the model files, for a computer that cannot reach Hugging Face. Files are known by their size here and by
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

    /// What could be this file.
    public func candidates(for file: ModelFile) -> [URL] { places[file.bytes] ?? [] }

    /// The models that are complete with what is here, and what is in `models` already.
    public func sets(for models: URL) throws -> [ModelSet] {
        let here = ModelSet.all.filter { !candidates(for: $0.files.max { $0.bytes < $1.bytes }!).isEmpty }
        guard !here.isEmpty else { throw StorageError("There are no models for Aforesaid in this folder.") }
        func missing(_ set: ModelSet) -> ModelFile? {
            set.files.first { candidates(for: $0).isEmpty && !set.isPresent($0, in: models) }
        }
        let complete = here.filter { missing($0) == nil }
        guard !complete.isEmpty else {
            throw StorageError("\(here[0].name) is not complete in this folder: \(missing(here[0])!.path) is missing.")
        }
        return complete
    }
}
