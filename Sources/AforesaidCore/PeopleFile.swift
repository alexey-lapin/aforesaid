import Foundation

/// People to take to another Mac: names and voices, and nothing about any recording.
public struct PeopleFile: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var voices: [Person.Voice]
    }
    public var version = 1
    public var people: [Entry]

    /// Everything is looked at before anything is saved.
    func check() throws {
        guard version == 1 else { throw StorageError("This file was made by a newer Aforesaid.") }
        for p in people {
            guard UUID(uuidString: p.id) != nil, p.voices.count <= Person.most,
                p.voices.allSatisfy({
                    (1...4096).contains($0.vector.count) && $0.vector.allSatisfy(\.isFinite) && $0.vector.contains { $0 != 0 }
                })
            else { throw StorageError("This is not a file with people from Aforesaid, or it is damaged.") }
            _ = try Person.checked(p.name)
        }
    }
}

public struct PeopleImport: Codable, Equatable, Sendable {
    public var added: Int
    /// Those who were known already, by their ID or name.
    public var known: Int
    public init(added: Int, known: Int) {
        self.added = added
        self.known = known
    }
}

extension Store {
    /// Everyone who has a name. Can read many files, so not on the main thread of the app.
    public func exportPeople() throws -> PeopleFile {
        let heard = try knownVoices()
        return PeopleFile(
            people: people().filter { $0.key == $0.value.id && $0.value.name != nil }.values.sorted { $0.id < $1.id }.map { p in
                let own = heard[p.id, default: []].map { Person.Voice(model: $0.model, vector: $0.voice.vector) }
                return .init(id: p.id, name: p.name!, voices: Person.newest(own + (p.voices ?? [])))
            })
    }

    /// Whoever has the same ID or the same name is the same person. The name here stays, and so do all recordings.
    public func importPeople(_ file: PeopleFile, at now: Date) throws -> PeopleImport {
        try file.check()
        var result = PeopleImport(added: 0, known: 0), all = people()
        for entry in file.people {
            let id = UUID(uuidString: entry.id)!.uuidString.lowercased(), name = try Person.checked(entry.name)
            // Forgetting them may have been interrupted here. What was said about them then does not count again.
            if all[id] == nil { try removeNamings(of: id) }
            var person: Person
            if let known = all[id] {
                person = known
                result.known += 1
            } else if let known = all.values.first(where: { $0.name?.compare(name, options: .caseInsensitive) == .orderedSame }) {
                person = known
                // The next file from there means this person too, even if the name has changed by then.
                var other = Person(name: nil, at: now)
                other.id = id
                other.mergedInto = known.id
                try save(other)
                result.known += 1
            } else {
                person = Person(name: name, at: now)
                person.id = id
                result.added += 1
            }
            person.voices = Person.newest(entry.voices + (person.voices ?? []))
            try save(person)
            all[id] = person
            for (key, known) in all where known.id == person.id { all[key] = person }
        }
        return result
    }
}
