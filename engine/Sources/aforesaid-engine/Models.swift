import AforesaidCore
import FluidAudio
import Foundation
import GigaAM

/// The models on disk. Only `download` uses the network.
struct Models {
    let folder: URL

    /// Checks every file and gets the missing or damaged ones, from `source` if there is one. A file appears in its place only after it was checked.
    func download(_ sets: [ModelSet], from source: ModelFolder?, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let total = Double(sets.reduce(0) { $0 + $1.bytes })
        var done = 0.0
        for (set, file) in sets.flatMap({ set in set.files.map { (set, $0) } }) {
            if (try? set.check(file, in: folder)) == nil {
                let before = done, target = set.place(file, in: folder)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Next to its place first, so that replacing it is one step.
                let staged = target.appendingPathExtension("new")
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: staged.path, isDirectory: &isFolder) {
                    guard !isFolder.boolValue else { throw StorageError("\(staged.path) is a folder and in the way.") }
                    try FileManager.default.removeItem(at: staged)  // left by a crash
                }
                if let source {
                    try copy(file, of: set, from: source, to: staged)
                } else {
                    let temporary = try await fetch(set.source(file)) { progress((before + Double($0)) / total) }
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    guard try ModelFile.hash(temporary) == file.sha256 else {
                        throw StorageError("The download of \(set.name) is damaged. Try again.")
                    }
                    try FileManager.default.moveItem(at: temporary, to: staged)
                }
                guard rename(staged.path, target.path) == 0 else {
                    throw StorageError("\(target.lastPathComponent) could not be replaced: \(String(cString: strerror(errno)))")
                }
            }
            done += Double(file.bytes)
            progress(done / total)
        }
    }

    /// Several files can have the same size. The copy is checked, not the original, because copying can go wrong too.
    private func copy(_ file: ModelFile, of set: ModelSet, from source: ModelFolder, to staged: URL) throws {
        var problem: (any Error)?
        for candidate in source.candidates(for: file) {
            do {
                try FileManager.default.copyItem(at: candidate, to: staged)
                if try ModelFile.hash(staged) == file.sha256 { return }
            } catch { problem = error }  // another one may be readable
            try? FileManager.default.removeItem(at: staged)
        }
        if let problem { throw problem }
        throw StorageError("\(set.name): \(file.path) is missing in the folder, damaged, or of another version.")
    }

    private func fetch(_ url: URL, _ progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        final class Watcher: NSObject, URLSessionDownloadDelegate {
            let progress: @Sendable (Int64) -> Void
            init(_ progress: @escaping @Sendable (Int64) -> Void) { self.progress = progress }
            func urlSession(_: URLSession, downloadTask _: URLSessionDownloadTask, didFinishDownloadingTo _: URL) {}
            func urlSession(
                _: URLSession, downloadTask _: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten n: Int64,
                totalBytesExpectedToWrite _: Int64
            ) { progress(n) }
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let temporary: URL, response: URLResponse
        do { (temporary, response) = try await session.download(from: url, delegate: Watcher(progress)) } catch {
            throw StorageError(
                "The download from huggingface.co failed: \(error.localizedDescription) If this Mac has a firewall app such as LuLu, allow aforesaid-engine there and try again. Without access, add the models from a folder."
            )
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw StorageError("\(url.lastPathComponent) could not be downloaded.")
        }
        return temporary
    }

    func loadSpeech() async throws -> Transcriber {
        try ModelSet.gigaam.check(in: folder)
        return try await Transcriber(model: .v4RNNT, store: ModelStore(directory: folder.appendingPathComponent("gigaam")))
    }

    func loadParakeet() async throws -> AsrManager {
        try ModelSet.parakeet.check(in: folder)
        let manager = AsrManager()
        try await manager.loadModels(AsrModels.loadLocal(from: folder.appendingPathComponent(ModelSet.parakeet.folder), version: .ultra))
        return manager
    }

    func loadSpeakers(live: Bool = false) async throws -> Nemotron3Diarizer {
        let config = Nemotron3Config.preset(named: live ? "fast" : "fast128")!, set = live ? ModelSet.liveSpeakers : .speakers
        try set.check(in: folder)
        if live {  // also needs the small file of the other set
            for file in ModelSet.speakers.files where !file.path.contains("/") { try ModelSet.speakers.check(file, in: folder) }
        }
        return Nemotron3Diarizer(
            config: config, models: try await Nemotron3Models.load(config: config, directory: folder.appendingPathComponent(set.folder)))
    }
}
