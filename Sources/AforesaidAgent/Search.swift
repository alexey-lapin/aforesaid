import AforesaidCore
import Foundation

/// Answers searches and keeps the index up to date in quiet moments.
@MainActor
final class Search {
    private let store: Store
    private let index: SearchIndex
    /// Nothing is read through while something is being recorded.
    private let mayWork: () -> Bool
    /// The state of the recordings that the index knows. Nil at first.
    private var seen: Int?
    private var working: Task<Void, Never>?
    private var left = 0
    private var restUntil = -Double.infinity
    private let clock: () -> Double

    init(store: Store, clock: @escaping () -> Double, mayWork: @escaping () -> Bool) {
        self.store = store
        self.clock = clock
        self.mayWork = mayWork
        index = SearchIndex(store: store)
    }

    /// Once a second.
    func tick() {
        guard working == nil, seen != store.changes, mayWork(), clock() >= restUntil else { return }
        restUntil = clock() + 5  // several changes often come together
        update()
    }

    private func update() {
        let state = store.changes
        working = Task { [index, weak self] in
            var isComplete = false
            do {
                let all = try await index.outdated()
                self?.left = all.count
                for id in all {
                    guard let self, self.mayWork() else { break }
                    // One text that cannot be read must not keep the others from being found.
                    do { try await index.add(id) } catch {
                        Log.server.error("A text was not added to the search: \(Log.kind(error), privacy: .public)")
                    }
                    self.left -= 1
                }
                isComplete = self?.left == 0
            } catch { Log.server.error("The search was not brought up to date: \(Log.kind(error), privacy: .public)") }
            if isComplete { self?.seen = state }
            self?.working = nil
        }
    }

    /// At once, because the text is in there too.
    func forget(_ id: String) {
        Task { [index] in
            do { try await index.forget(id) } catch {
                Log.server.error("A deleted text is still in the search: \(Log.kind(error), privacy: .public)")
            }
        }
    }

    func rebuild() async throws {
        try await index.reset()
        seen = nil
        restUntil = -Double.infinity
        tick()
    }

    func find(_ r: SearchRequest) async throws -> SearchResult {
        guard r.text.count <= 500 else { throw APIError("This is too long to search for.") }
        await catchUp()
        let limit = min(max(r.limit ?? 50, 1), 500), store = store
        let speakers = try await inBackground { try r.person.map { try voices(of: $0, store) } }
        var found: [SearchIndex.Found]
        do { found = try await index.find(r, speakers: speakers, limit: limit + 1) } catch {
            // If the index is damaged, it is made again now.
            seen = nil
            await catchUp()
            found = try await index.find(r, speakers: speakers, limit: limit + 1)
        }
        let more = found.count > limit
        if more { found.removeLast() }
        let ids = Dictionary(found.map { ($0.recording, $0.revision) }) { first, _ in first }
        let context = try await inBackground { try Self.context(ids, store) }
        var hits: [SearchHit] = []
        for f in found {
            guard let (m, names) = context[f.recording] else { continue }  // deleted a moment ago
            hits.append(
                SearchHit(
                    recording: m.id, title: m.title, startedAt: m.startedAt, timeZone: m.timeZone, line: f.line, start: f.start,
                    speaker: Transcript.name(f.speaker, names), text: f.text, marks: await index.marks(r.text, in: f.text)))
        }
        return SearchResult(hits: hits, more: more, left: left)
    }

    /// What has just been finished should be found too. An update that is under way may have begun before it.
    private func catchUp() async {
        for _ in 0..<2 where seen != store.changes && mayWork() {
            if working == nil { update() }
            await working?.value
        }
    }

    private nonisolated static func context(_ ids: [String: Int?], _ store: Store) throws -> [String: (Recording, [String: String])] {
        var out: [String: (Recording, [String: String])] = [:]
        for (id, revision) in ids {
            guard let m = try? store.find(id) else { continue }
            out[id] = (m, try store.names(id, revision))
        }
        return out
    }
}

/// Which speakers of which recordings are this person.
private func voices(of person: String, _ store: Store) throws -> [(recording: String, speaker: String)] {
    if person.lowercased() == "you" { return try store.list().map { ($0.id, "you") } }
    let people = try store.peopleList().filter { $0.name?.compare(person, options: .caseInsensitive) == .orderedSame }
    guard !people.isEmpty else { throw APIError("There is nobody called \(person).") }
    return try people.flatMap { person in
        try person.recordings.flatMap { r -> [(recording: String, speaker: String)] in
            let m = try store.find(r.id)
            return try store.identities(m.id, m.transcript?.revision).filter {
                $0.value.person == person.id && $0.value.source != .suggested
            }
            .map { (m.id, $0.key) }
        }
    }
}
