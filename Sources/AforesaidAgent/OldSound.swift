import AforesaidCore
import Foundation

/// Deletes the sound of old recordings. Because that cannot be undone, sound must be found due at 24 looks in a row, one per hour
/// in which the Mac was awake. A wrong date or a mistaken setting can be put right in that time, and then the count starts again.
@MainActor
final class OldSound {
    static let looks = 24, pause = 3600.0
    private let store: Store
    private let mac: Mac
    /// Sound that someone may be listening to.
    private let inUse: (String) -> Bool
    private var looked: Double
    private var ready: [String] = []

    init(store: Store, mac: Mac, inUse: @escaping (String) -> Bool) {
        self.store = store
        self.mac = mac
        self.inUse = inUse
        looked = mac.clock()  // starting the app again and again must not count as hours
    }

    /// Once a second while nothing is being recorded. Deletes one recording's sound at a time, so that a call never waits long.
    func tick(days: Int) {
        if mac.clock() - looked >= Self.pause {
            looked = mac.clock()
            attempt(Log.sound, "Looking for old sound") { try look(days) }
        } else if let id = ready.popLast() {
            attempt(Log.sound, "Deleting old sound") {
                let m = try store.find(id), now = mac.date()
                guard !inUse(id), store.soundIsDue(m, days: days, at: now) || store.soundRemains(m) else { return }
                try store.deleteSound(id, at: now)
            }
        }
    }

    private func look(_ days: Int) throws {
        // If the counts are lost, they start again.
        let before = (try? JSON.decoder.decode([String: Int].self, from: Data(contentsOf: store.dueFile))) ?? [:]
        let now = mac.date(), all = try store.list()
        var counts: [String: Int] = [:]
        for m in all where store.soundIsDue(m, days: days, at: now) { counts[m.id] = min((before[m.id] ?? 0) + 1, Self.looks) }
        if counts != before { try store.write(counts, to: store.dueFile) }
        ready = counts.filter { $0.value >= Self.looks }.map(\.key) + all.filter(store.soundRemains).map(\.id)
    }
}
