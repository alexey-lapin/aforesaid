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

    private struct Counts: Codable, Equatable {
        var days: Int
        var looks: [String: Int]
    }

    /// The user chose a period. Whatever it was before, the time for changing one's mind begins again.
    func restart() throws {
        ready = []
        if FileManager.default.fileExists(atPath: store.dueFile.path) { try FileManager.default.removeItem(at: store.dueFile) }
    }

    /// Once a second while nothing is being recorded. Deletes one recording's sound at a time, so that a call never waits long.
    func tick(days: Int) {
        if mac.clock() - looked >= Self.pause {
            looked = mac.clock()
            attempt(Log.sound, "Looking for old sound") { try look(days) }
        } else if let id = ready.popLast() {
            attempt(Log.sound, "Deleting old sound") {
                let m = try store.find(id), now = mac.date()
                guard isChosen(days), !inUse(id), store.soundIsDue(m, days: days, at: now) || store.isDeletingSound(m) else { return }
                try store.deleteSound(id, at: now)
            }
        }
    }

    /// The file is asked too, in case it was lost or changed while the app runs.
    private func isChosen(_ days: Int) -> Bool { days > 0 && (try? store.loadSettings().keepAudioDays) == days }

    private func look(_ days: Int) throws {
        guard isChosen(days) else { return try restart() }
        // If the counts are lost or belong to another period, they start again.
        let file = try? JSON.decoder.decode(Counts.self, from: Data(contentsOf: store.dueFile))
        let before = file?.days == days ? file!.looks : [:], now = mac.date(), all = try store.list()
        var looks: [String: Int] = [:]
        for m in all where store.soundIsDue(m, days: days, at: now) { looks[m.id] = min((before[m.id] ?? 0) + 1, Self.looks) }
        let counts = Counts(days: days, looks: looks)
        if counts != file { try store.write(counts, to: store.dueFile) }
        ready = looks.filter { $0.value >= Self.looks }.map(\.key) + all.filter(store.isDeletingSound).map(\.id)
    }
}
