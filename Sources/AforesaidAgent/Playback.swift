import AforesaidCore
import Foundation

/// Keeps the merged file, with everybody's voice, next to each recording. It can be made again as long as the originals are there.
@MainActor
final class Playback {
    private let store: Store
    private let mix: @Sendable (_ folder: URL, _ output: URL) throws -> Void
    private let compare: @Sendable (_ file: URL, _ folder: URL) throws -> Void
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
        compare = mac.compareMerged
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
                // It may still have what can no longer be read.
                let old = store.folder(id).appendingPathComponent(Store.oldMergedFile)
                if !problems.isEmpty, FileManager.default.fileExists(atPath: old.path) { return Sound(url: old, problems: problems) }
                guard hasOriginals else { throw APIError("The merged sound of \(id) is missing, and the originals were deleted.") }
                try FileManager.default.createDirectory(
                    at: store.work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try mix(store.folder(id), temporary)
                chmod(temporary.path, 0o600)
                // If the recording was deleted meanwhile, its folder is gone and this fails.
                guard rename(temporary.path, final.path) == 0 else { throw APIError("The sound of \(id) could not be prepared.") }
                store.changed()  // a page may show the files
                return Sound(url: final, problems: problems)
            }
            if case .failure(let e) = result {
                Log.sound.error("Preparing sound failed: \(Log.kind(e), privacy: .public)")
                try? FileManager.default.removeItem(at: temporary)
            }
            DispatchQueue.main.async { self.waiting.removeValue(forKey: id)?.forEach { $0(result) } }
        }
    }

    /// Makes the merged file if it is missing and compares it with the originals. Gives the files that were compared, or nil if the originals
    /// must stay.
    func compareWithOriginals(_ m: Recording, _ done: @escaping @MainActor @Sendable (SoundFingerprint?) -> Void) {
        file(m.id, ahead: true) { [self] result in
            guard case .success(let sound) = result, sound.problems.isEmpty, sound.url == url(m.id) else { return done(nil) }
            queue.async { [store, compare] in
                // Taken before the comparison, so that a change meanwhile shows.
                let files = attempt(Log.sound, "Comparing merged sound") {
                    let files = try store.fingerprint(m, .all)
                    try compare(sound.url, store.folder(m.id))
                    return files
                }
                DispatchQueue.main.async { done(files) }
            }
        }
    }
}
