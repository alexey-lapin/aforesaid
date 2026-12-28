import Foundation
import Synchronization

/// Gets one file of a known size. Nobody has to trust the server for that: it cannot fill the disk, and what it sent is checked afterwards.
public enum ModelDownload {
    public static func fetch(_ url: URL, bytes: Int, _ progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let watcher = Watcher(limit: Int64(bytes), progress), host = url.host() ?? "the server"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 6 * 3600  // also one that never stops sending a little
        // With `session.download`, macOS would not say how much has arrived.
        let session = URLSession(configuration: configuration, delegate: watcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        let other = StorageError("\(host) sent something else than \(url.lastPathComponent), for example a page to sign in.")
        let temporary: URL
        do {
            temporary = try await withCheckedThrowingContinuation { done in
                watcher.state.withLock { $0.done = done }
                task.resume()
            }
        } catch {
            if watcher.state.withLock({ $0.isTooLarge }) { throw other }
            throw StorageError(
                "The download from \(host) failed: \(error.localizedDescription) If this computer has a firewall app such as LuLu, allow aforesaid-engine there and try again. Without access, add the models from a folder."
            )
        }
        do {
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            if [401, 403].contains(status) { throw StorageError("\(host) does not give out \(url.lastPathComponent) without a login.") }
            if (300..<400).contains(status) { throw StorageError("\(host) passes this on to an address without https.") }
            guard status == 200 else { throw StorageError("\(host) does not have \(url.lastPathComponent) (\(status)).") }
            guard try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes else { throw other }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        return temporary
    }

    /// Mirrors often keep large files on another host. The checksum covers that, but the way there has to stay encrypted.
    static func mayFollow(from: URL?, to: URL?) -> Bool { to?.scheme == "https" || from?.scheme != "https" }

    private final class Watcher: NSObject, URLSessionDownloadDelegate {
        let limit: Int64, progress: @Sendable (Int64) -> Void
        struct State {
            var isTooLarge = false
            var file: Result<URL, any Error>?
            var done: CheckedContinuation<URL, any Error>?
        }
        let state = Mutex(State())
        init(limit: Int64, _ progress: @escaping @Sendable (Int64) -> Void) {
            self.limit = limit
            self.progress = progress
        }
        func urlSession(_: URLSession, downloadTask _: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
            // Gone as soon as this returns.
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent("model-" + UUID().uuidString)
            let result = Result {
                try FileManager.default.moveItem(at: file, to: kept)
                return kept
            }
            state.withLock { $0.file = result }
        }
        func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let (done, file) = state.withLock { s in
                defer { s.done = nil }
                return (s.done, s.file)
            }
            done?.resume(with: error.map { .failure($0) } ?? file ?? .failure(URLError(.unknown)))
        }
        func urlSession(
            _: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten n: Int64,
            totalBytesExpectedToWrite all: Int64
        ) {
            guard n <= limit, all <= limit else {
                state.withLock { $0.isTooLarge = true }
                return task.cancel()
            }
            progress(n)
        }
        func urlSession(
            _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest: URLRequest
        ) async -> URLRequest? {
            ModelDownload.mayFollow(from: task.originalRequest?.url, to: newRequest.url) ? newRequest : nil
        }
    }
}
