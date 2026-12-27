import AforesaidCore
import Foundation

/// Deletes the sound of old recordings: first the originals, later the merged file. Because that cannot be undone, sound must be found
/// due at 24 looks in a row, one per hour in which the Mac was awake. A wrong date or a mistaken choice can be put right in that time,
/// and then the count starts again.
@MainActor
final class OldSound {
    static let looks = 24, pause = 3600.0
    private let store: Store
    private let mac: Mac
    private let playback: Playback
    private var looked: Double
    private var ready: [String] = []
    /// Whose merged file was examined since the last look and can stand in for the originals.
    private var examined: Set<String> = []
    private(set) var isExamining = false

    init(store: Store, mac: Mac, playback: Playback) {
        self.store = store
        self.mac = mac
        self.playback = playback
        looked = mac.clock()  // starting the app again and again must not count as hours
    }

    private struct Counts: Codable, Equatable {
        struct Count: Codable, Equatable {
            var kind: SoundKind
            var looks: Int
        }
        var keeping: Keeping
        var recordings: [String: Count]
    }

    /// The user chose a period. Whatever it was before, the time for changing one's mind begins again.
    func restart() throws {
        ready = []
        if FileManager.default.fileExists(atPath: store.dueFile.path) { try FileManager.default.removeItem(at: store.dueFile) }
    }

    /// The same for one recording.
    func restart(_ id: String) throws {
        ready.removeAll { $0 == id }
        guard var counts = counts(), counts.recordings.removeValue(forKey: id) != nil else { return }
        try store.write(counts, to: store.dueFile)
    }

    /// Once a second while nothing is being recorded. Deletes one recording's sound at a time, so that a call never waits long.
    func tick(_ keeping: Keeping) {
        if mac.clock() - looked >= Self.pause {
            looked = mac.clock()
            attempt(Log.sound, "Looking for old sound") { try look(keeping) }
        } else if !isExamining, let id = ready.popLast() {
            attempt(Log.sound, "Deleting old sound") { try delete(id, keeping) }
        }
    }

    private func delete(_ id: String, _ keeping: Keeping) throws {
        let m = try store.find(id), now = mac.date(), unfinished = store.unfinishedDeletion(m)
        guard isChosen(keeping), !playback.isInUse(id), let kind = unfinished ?? store.dueSound(m, keeping, at: now) else { return }
        if kind == .originals, !examined.contains(id) {
            isExamining = true
            return playback.canReplaceOriginals(m, again: unfinished != nil) { [self] good in
                isExamining = false
                guard good else { return }
                // Everything is asked again at the next tick, because this took a while.
                examined.insert(id)
                ready.append(id)
            }
        }
        try store.deleteSound(id, kind, at: now)
    }

    /// The file is asked too, in case it was lost or changed while the app runs.
    private func isChosen(_ keeping: Keeping) -> Bool { keeping != .forGood && (try? store.loadSettings().keeping) == keeping }

    private func counts() -> Counts? { try? JSON.decoder.decode(Counts.self, from: Data(contentsOf: store.dueFile)) }

    private func look(_ keeping: Keeping) throws {
        examined = []
        guard isChosen(keeping) else { return try restart() }
        // If the counts are lost or belong to another period, they start again.
        let file = counts(), before = file?.keeping == keeping ? file!.recordings : [:], now = mac.date(), all = try store.list()
        var found: [String: Counts.Count] = [:]
        for m in all {
            guard let kind = store.dueSound(m, keeping, at: now) else { continue }
            let last = before[m.id].flatMap { $0.kind == kind ? $0.looks : nil } ?? 0
            found[m.id] = .init(kind: kind, looks: min(last + 1, Self.looks))
        }
        let new = Counts(keeping: keeping, recordings: found)
        if new != file { try store.write(new, to: store.dueFile) }
        ready = found.filter { $0.value.looks >= Self.looks }.map(\.key) + all.filter { store.unfinishedDeletion($0) != nil }.map(\.id)
    }
}
