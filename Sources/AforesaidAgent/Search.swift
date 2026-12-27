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
    /// The index that this is about. It can be deleted and made again.
    private var generation: Int?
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
            var isComplete = false, failed = 0, generation: Int?
            do {
                let all = try await index.outdated()
                generation = await index.current()
                self?.left = all.count
                for id in all {
                    guard let self, self.mayWork() else { break }
                    // One text that cannot be read must not keep the others from being found.
                    do {
                        try await index.add(id)
                        self.left -= 1
                    } catch {
                        failed += 1
                        Log.server.error("A text was not added to the search: \(Log.kind(error), privacy: .public)")
                    }
                }
                let now = await index.current()
                isComplete = self?.left == 0 && now != nil && now == generation
            } catch { Log.server.error("The search was not brought up to date: \(Log.kind(error), privacy: .public)") }
            if isComplete {
                self?.seen = state
                self?.generation = generation
            }
            if failed > 0, let self { restUntil = clock() + 60 }
            self?.working = nil
        }
    }

    /// At once, because the text is in there too.
    func forget(_ id: String) async throws {
        do { try await index.forget(id) } catch {
            // Then all of it goes. It is made again from the recordings that are left.
            seen = nil
            try await index.reset()
        }
    }

    func rebuild() async throws {
        guard mayWork() else { throw APIError("Not while something is being recorded.") }
        await working?.value
        guard mayWork() else { throw APIError("Not while something is being recorded.") }
        try await index.reset()
        seen = nil
        restUntil = -Double.infinity
        tick()
    }

    func find(_ r: SearchRequest) async throws -> SearchResult {
        guard r.text.count <= 500 else { throw APIError("This is too long to search for.") }
        let before = store.changes, result = try await look(r)
        // Something was deleted, renamed or written again meanwhile.
        return before == store.changes ? result : try await look(r)
    }

    private func look(_ r: SearchRequest) async throws -> SearchResult {
        if await index.current() != generation { seen = nil }
        await catchUp()
        // Texts wait during a call, but whoever searches should know that some are missing.
        if seen != store.changes { left = (try? await index.outdated().count) ?? max(left, 1) }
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
            guard let (m, names) = context[f.recording] else { continue }
            hits.append(
                SearchHit(
                    recording: m.id, title: m.title, startedAt: m.startedAt, timeZone: m.timeZone, line: f.line, start: f.start,
                    speaker: Transcript.name(f.speaker, names), text: f.text, marks: f.marks))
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
            // Deleted a moment ago, or there is a newer text.
            guard let m = try? store.find(id), m.transcript?.revision == revision else { continue }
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
