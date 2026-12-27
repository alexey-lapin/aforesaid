import AforesaidCore
import Foundation

/// Who the speakers are.
extension Controller {
    func name(_ id: String, _ change: SpeakerChange) throws {
        let m = try store.find(id)
        // The name of a person can change with it, and that shows in other recordings.
        try changePeople(in: m.id) { try store.name(m.id, change, live: live.text(of: m.id), at: mac.date()) }
    }
    func rename(person id: String, _ name: String) throws { try changePeople { try store.setName(of: id, name) } }
    func merge(person id: String, into other: String) throws { try changePeople { try store.merge(id, into: other) } }
    func importPeople(_ file: PeopleFile) throws -> PeopleImport {
        var result = PeopleImport(added: 0, known: 0)
        try changePeople { result = try store.importPeople(file, at: mac.date()) }
        return result
    }
    func forget(person id: String) throws { try changePeople { try store.forget(id) { live.text(of: $0) } } }

    /// The copies for reading show names too, so those that would now say something else are written again.
    private func changePeople(in recording: String? = nil, _ work: () throws -> Void) throws {
        func named() throws -> [String: Set<String>] {
            try store.peopleList().reduce(into: [:]) { all, person in
                for r in person.recordings { all[r.id, default: []].insert(person.id + (person.name ?? "")) }
            }
        }
        let before = try named(), result = Result { try work() }  // even if it failed halfway, copies show what is saved
        let after = try named()
        for id in Set(before.keys).union(after.keys).union([recording].compactMap(\.self)) where before[id] != after[id] || id == recording
        {
            if try store.find(id).transcript?.revision != nil { jobs.refreshCopy(id) }
        }
        onChange()
        try result.get()
    }
}
