import AforesaidCore
import FluidAudio
import Foundation
import GigaAM

/// The models on disk. Only `download` uses the network.
struct Models {
    let folder: URL

    /// Checks every file and gets the missing or damaged ones. A file appears in its place only after it was checked.
    func download(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = ModelFile.all + ModelFile.liveSpeakers + ModelFile.voices
        let total = Double(files.reduce(0) { $0 + $1.bytes })
        var done = 0.0
        for file in files {
            if (try? file.check(in: folder)) == nil {
                let before = done
                let temporary = try await fetch(file.source) { progress((before + Double($0)) / total) }
                defer { try? FileManager.default.removeItem(at: temporary) }
                guard try ModelFile.hash(temporary) == file.sha256 else {
                    throw StorageError("The download of \(file.path) is damaged. Try again.")
                }
                let target = folder.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Next to its place first, so that replacing it is one step.
                let staged = target.appendingPathExtension("new")
                try? FileManager.default.removeItem(at: staged)
                try FileManager.default.moveItem(at: temporary, to: staged)
                guard rename(staged.path, target.path) == 0 else {
                    throw StorageError("\(file.path) could not be replaced: \(String(cString: strerror(errno)))")
                }
            }
            done += Double(file.bytes)
            progress(done / total)
        }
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
                "The download from huggingface.co failed: \(error.localizedDescription) If this Mac has a firewall app such as LuLu, allow aforesaid-engine there and try again."
            )
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw StorageError("\(url.lastPathComponent) could not be downloaded.")
        }
        return temporary
    }

    func loadSpeech() async throws -> Transcriber {
        for file in ModelFile.all where file.path.hasPrefix(ModelFile.speechFolder) { try file.check(in: folder) }
        return try await Transcriber(model: .v4RNNT, store: ModelStore(directory: folder.appendingPathComponent("gigaam")))
    }

    func loadSpeakers(live: Bool = false) async throws -> Nemotron3Diarizer {
        let files = ModelFile.all.filter { $0.path.hasPrefix(ModelFile.speakerFolder) && !(live && $0.path.contains(".mlmodelc/")) }
        for file in files + (live ? ModelFile.liveSpeakers : []) { try file.check(in: folder) }
        let config = Nemotron3Config.preset(named: live ? "fast" : "fast128")!
        return Nemotron3Diarizer(
            config: config,
            models: try await Nemotron3Models.load(config: config, directory: folder.appendingPathComponent(ModelFile.speakerFolder)))
    }
}
