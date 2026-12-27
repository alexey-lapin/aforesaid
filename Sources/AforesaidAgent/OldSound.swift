import AforesaidCore
import Foundation

/// Deletes the sound of old recordings: first the originals, later the merged file. Because that cannot be undone, sound must be found
/// due at 24 looks in a row, one per hour in which the Mac was awake. A wrong date or a mistaken choice can be put right in that time,
/// and then the count starts again.
@MainActor
final class OldSound {
    static let looks = 24, pause = 3600.0

    /// One decision, from the look that made it to the deletion. Whatever changes in between ends it.
    private struct Candidate {
        var id: String
        var kind: SoundKind
        /// All sound files as they were at the looks, or for the originals when they were compared. Nil if that is still to be done.
        var files: SoundFingerprint?
    }
    private let store: Store
    private let mac: Mac
    private let playback: Playback
    private var looked: Double
    private var ready: [Candidate] = []
    /// Another number means that decisions from before no longer count.
    private var round = 0
    private(set) var isComparing = false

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
            /// What would go. Other files start the count again.
            var files: SoundFingerprint
        }
        var keeping: Keeping
        var recordings: [String: Count]
    }

    private func forgetDecisions() {
        ready = []
        round += 1
    }

    /// The user chose a period. Whatever it was before, the time for changing one's mind begins again.
    func restart() throws {
        forgetDecisions()
        if FileManager.default.fileExists(atPath: store.dueFile.path) { try FileManager.default.removeItem(at: store.dueFile) }
    }

    /// The same for one recording. Those of others are made again at the next look.
    func restart(_ id: String) throws {
        forgetDecisions()
        guard var counts = counts(), counts.recordings.removeValue(forKey: id) != nil else { return }
        try store.write(counts, to: store.dueFile)
    }

    /// Once a second while nothing is being recorded. Deletes one recording's sound at a time, so that a call never waits long.
    func tick(_ keeping: Keeping) {
        if mac.clock() - looked >= Self.pause {
            looked = mac.clock()
            forgetDecisions()
            attempt(Log.sound, "Looking for old sound") { try look(keeping) }
        } else if !isComparing, let next = ready.popLast() {
            attempt(Log.sound, "Deleting old sound") { try delete(next, keeping) }
        }
    }

    private func delete(_ c: Candidate, _ keeping: Keeping) throws {
        let m = try store.find(c.id), now = mac.date()
        // Everything is asked again, because the date, the choice and the files can have changed since the look.
        guard isChosen(keeping), !playback.isInUse(c.id), store.dueSound(m, keeping, at: now) == c.kind,
            let counts = counts(), counts.keeping == keeping,
            counts.recordings[c.id] == .init(kind: c.kind, looks: Self.looks, files: try store.fingerprint(m, c.kind))
        else { return }
        guard let files = c.files else { return compare(m) }
        try store.deleteSound(c.id, c.kind, files, at: now)
    }

    private func compare(_ m: Recording) {
        isComparing = true
        playback.compareWithOriginals(m) { [self, round] files in
            isComparing = false
            guard let files, round == self.round else { return }
            ready.append(.init(id: m.id, kind: .originals, files: files))
        }
    }

    /// The file is asked too, in case it was lost or changed while the app runs.
    private func isChosen(_ keeping: Keeping) -> Bool { keeping != .forGood && (try? store.loadSettings().keeping) == keeping }

    private func counts() -> Counts? { try? JSON.decoder.decode(Counts.self, from: Data(contentsOf: store.dueFile)) }

    private func look(_ keeping: Keeping) throws {
        let now = mac.date()
        let all = try store.list()
        for m in all where store.hasUnfinishedDeletion(m.id) {
            attempt(Log.sound, "Settling an interrupted deletion") { try store.settleDeletion(m.id) }
        }
        guard isChosen(keeping) else { return try restart() }
        // If the counts are lost or belong to another period, they start again.
        let file = counts(), before = file?.keeping == keeping ? file!.recordings : [:]
        var found: [String: Counts.Count] = [:]
        for m in all {
            guard !store.hasUnfinishedDeletion(m.id), let kind = store.dueSound(m, keeping, at: now),
                let files = attempt(Log.sound, "Looking at sound files", { try store.fingerprint(m, kind) })
            else { continue }
            let last = before[m.id].flatMap { $0.kind == kind && $0.files == files ? $0.looks : nil } ?? 0
            found[m.id] = .init(kind: kind, looks: min(last + 1, Self.looks), files: files)
        }
        let new = Counts(keeping: keeping, recordings: found)
        if new != file { try store.write(new, to: store.dueFile) }
        ready = found.filter { $0.value.looks >= Self.looks }.map {
            Candidate(id: $0.key, kind: $0.value.kind, files: $0.value.kind == .all ? $0.value.files : nil)
        }
    }
}
