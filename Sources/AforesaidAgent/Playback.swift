import AforesaidCore
import Foundation

/// Keeps the file for listening next to each recording. It can always be made again.
@MainActor
final class Playback {
    private let store: Store
    private let mix: @Sendable (_ folder: URL, _ output: URL) throws -> Void
    private var waiting: [String: [(Result<URL, any Error>) -> Void]] = [:]
    /// One at a time and with low priority, so that a call being recorded does not notice.
    private let queue = DispatchQueue(label: "aforesaid.playback", qos: .utility)

    init(store: Store, mix: @escaping @Sendable (URL, URL) throws -> Void) {
        self.store = store
        self.mix = mix
    }

    private func url(_ id: String) -> URL { store.folder(id).appendingPathComponent("playback.m4a") }

    /// The file of a finished recording. The first time can take a few seconds per hour of sound.
    func file(_ id: String, _ done: @escaping (Result<URL, any Error>) -> Void) {
        do {
            guard try store.find(id).state != .recording else { throw APIError("\(id) is still being recorded.") }
        } catch { return done(.failure(error)) }
        let final = url(id)
        if FileManager.default.fileExists(atPath: final.path) { return done(.success(final)) }
        waiting[id, default: []].append(done)
        guard waiting[id]!.count == 1 else { return }
        queue.async { [store, mix] in
            let temporary = store.work.appendingPathComponent("\(UUID().uuidString).m4a")
            let result = Result {
                try FileManager.default.createDirectory(
                    at: store.work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try mix(store.folder(id), temporary)
                chmod(temporary.path, 0o600)
                // If the recording was deleted meanwhile, its folder is gone and this fails.
                guard rename(temporary.path, final.path) == 0 else { throw APIError("The sound of \(id) could not be prepared.") }
                return final
            }
            if case .failure(let e) = result {
                Log.sound.error("Preparing sound failed: \(Log.kind(e), privacy: .public)")
                try? FileManager.default.removeItem(at: temporary)
            }
            DispatchQueue.main.async { self.waiting.removeValue(forKey: id)?.forEach { $0(result) } }
        }
    }
}
