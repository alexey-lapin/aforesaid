import AforesaidCore
import Foundation

/// Keeps the merged file, with everybody's voice, next to each recording. It can be made again as long as the originals are there.
@MainActor
final class Playback {
    private let store: Store
    private let mix: @Sendable (_ folder: URL, _ output: URL) throws -> Void
    private let examine: @Sendable (_ file: URL, _ folder: URL, _ heard: Bool) throws -> Void
    struct Sound {
        var url: URL
        /// Tracks that cannot be read, so that one voice alone does not pass for the whole call.
        var problems: [String]
    }
    private var waiting: [String: [(Result<Sound, any Error>) -> Void]] = [:]
    /// One at a time and with low priority, so that a call being recorded does not notice.
    private let queue = DispatchQueue(label: "aforesaid.playback", qos: .utility)

    init(store: Store, mac: Mac) {
        self.store = store
        clock = mac.clock
        mix = mac.mix
        examine = mac.examineMerged
    }

    private let clock: () -> Double
    /// When each recording was last asked for.
    private var used: [String: Double] = [:]
    /// Someone may still be listening, also when the browser has the whole file already.
    func isInUse(_ id: String) -> Bool { waiting[id] != nil || used[id].map { clock() - $0 < 12 * 3600 } ?? false }
    private func url(_ id: String) -> URL { store.folder(id).appendingPathComponent(Store.mergedFile) }

    /// The file of a finished recording. The first time can take a few seconds per hour of sound.
    /// `ahead` makes it before anyone asked.
    func file(_ id: String, ahead: Bool = false, _ done: @escaping (Result<Sound, any Error>) -> Void) {
        let m: Recording
        do {
            m = try store.find(id)
            guard m.state != .recording else { throw APIError("\(id) is still being recorded.") }
            guard m.audioDeletedAt == nil else { throw APIError("The sound of \(id) was deleted.") }
        } catch { return done(.failure(error)) }
        if !ahead { used[id] = clock() }
        let final = url(id)
        waiting[id, default: []].append(done)
        guard waiting[id]!.count == 1 else { return }
        queue.async { [store, mix, hasOriginals = m.originalsGone == nil] in
            let temporary = store.work.appendingPathComponent("\(UUID().uuidString).m4a")
            let result = Result {
                let problems = hasOriginals ? soundProblems(store.folder(id)) : []
                if let size = try? FileManager.default.attributesOfItem(atPath: final.path)[.size] as? Int, size > 0 {
                    return Sound(url: final, problems: problems)
                }
                guard hasOriginals else { throw APIError("The merged sound of \(id) is missing, and the originals were deleted.") }
                try FileManager.default.createDirectory(
                    at: store.work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try mix(store.folder(id), temporary)
                chmod(temporary.path, 0o600)
                // If the recording was deleted meanwhile, its folder is gone and this fails.
                guard rename(temporary.path, final.path) == 0 else { throw APIError("The sound of \(id) could not be prepared.") }
                try? FileManager.default.removeItem(at: store.folder(id).appendingPathComponent(Store.oldMergedFile))
                return Sound(url: final, problems: problems)
            }
            if case .failure(let e) = result {
                Log.sound.error("Preparing sound failed: \(Log.kind(e), privacy: .public)")
                try? FileManager.default.removeItem(at: temporary)
            }
            DispatchQueue.main.async { self.waiting.removeValue(forKey: id)?.forEach { $0(result) } }
        }
    }

    /// Whether the originals may go: everything recorded can be heard in the merged file. Makes it first if it is missing.
    /// `again` means that some originals are gone already, so that it can only be examined.
    func canReplaceOriginals(_ m: Recording, again: Bool, _ done: @escaping @MainActor @Sendable (Bool) -> Void) {
        func examineIt() {
            queue.async { [store, examine, file = url(m.id)] in
                let good =
                    attempt(Log.sound, "Examining merged sound") { try examine(file, store.folder(m.id), m.heardMic || m.heardRemote) }
                    != nil
                DispatchQueue.main.async { done(good) }
            }
        }
        if again { return examineIt() }
        file(m.id, ahead: true) { result in
            guard case .success(let sound) = result, sound.problems.isEmpty else { return done(false) }
            examineIt()
        }
    }
}
