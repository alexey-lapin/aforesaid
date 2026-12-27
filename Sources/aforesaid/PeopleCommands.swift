import AforesaidCore
import ArgumentParser
import Foundation

struct Name: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Say who a speaker is, or list the speakers.",
        discussion:
            "Example: aforesaid name latest 2 \"Tom\". Works during a recording too. A name that is known already means the same person.")
    @Argument var recording = "latest"
    @Argument(help: "The number of the speaker.") var speaker: Int?
    @Argument var name: String?
    @Flag(help: "The number is from the live text. Without a transcript it always is.") var live = false
    @Flag(help: "The speaker is not who it says.") var wrong = false
    @OptionGroup var output: Output
    func validate() throws {
        if speaker == nil, wrong { throw ValidationError("Say which speaker.") }
        if wrong, name != nil { throw ValidationError("Use either a name or --wrong.") }
    }
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording), path = "recordings/\(Client.escaped(m.id))/speakers"
            let revision = live ? nil : m.transcript?.revision
            if let speaker, name != nil || wrong {
                let id = "s\(speaker)", known: RecordingSpeakers = try await Client.call("GET", path)
                let now = (revision == nil ? known.live : known.transcript)[id]
                if wrong, now == nil { throw APIError("Nobody is named as speaker \(speaker).") }
                let change = SpeakerChange(revision: revision, speaker: id, name: name, not: wrong ? now?.person : nil)
                let _: [String: String] = try await Client.call("POST", path, body: change)
            }
            let all: RecordingSpeakers = try await Client.call("GET", path)
            if output.json { return try printJSON(all) }
            let lines =
                try revision.map { try Client.store.transcript(m.id, $0).lines } ?? Client.store.liveText(m.id).segments.flatMap(\.lines)
            let numbers = Set(lines.compactMap { $0.speaker.flatMap(Transcript.number) }).filter { speaker == nil || $0 == speaker }
                .sorted()
            if numbers.isEmpty { print("No speakers yet.") }
            for n in numbers {
                let who = (revision == nil ? all.live : all.transcript)["s\(n)"]
                print("\(n)  \(who?.name.map { who?.source == .suggested ? "perhaps \($0)" : $0 } ?? "no name")")
            }
        }
    }
}

struct People: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show and change the people you named.",
        subcommands: [Ls.self, Rename.self, Unname.self, Merge.self, Forget.self, Export.self, Import.self],
        defaultSubcommand: Ls.self)

    /// By name, or by the beginning of the ID when there is no name or several people share it.
    static func find(_ who: String) throws -> PersonSummary {
        let all = try Client.store.peopleList()
        let named = all.filter { $0.name?.compare(who, options: .caseInsensitive) == .orderedSame }
        let found = named.isEmpty && who.count >= 4 ? all.filter { $0.id.hasPrefix(who.lowercased()) } : named
        guard let one = found.first else { throw APIError("There is nobody called \(who).") }
        guard found.count == 1 else {
            throw APIError("Several people fit. Use the ID: \(found.map { String($0.id.prefix(8)) }.joined(separator: ", ")).")
        }
        return one
    }
    static func show(_ all: [PersonSummary]) {
        if all.isEmpty { print("Nobody is named yet. See: aforesaid help name") }
        for p in all {
            print(
                "\(p.id.prefix(8))  \(p.name ?? "no name")  \(p.recordings.count == 1 ? "1 recording" : "\(p.recordings.count) recordings")"
            )
        }
    }

    struct Export: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Save names and voices to a file, for another computer.",
            discussion: "The file has nothing from any recording except how each person sounds. Whoever has it can recognize these voices.")
        @Argument(help: "A new file.", completion: .file()) var file: String
        func run() async throws {
            try await Client.run {
                let all = try Client.store.exportPeople(), url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
                guard !all.people.isEmpty else { throw APIError("Nobody has a name yet.") }
                guard !FileManager.default.fileExists(atPath: url.path) else { throw APIError("\(file) exists already.") }
                let data = try JSON.encoder.encode(all)
                guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                    throw APIError("\(file) could not be written.")
                }
                print("Saved \(all.people.count), \(all.people.count { !$0.voices.isEmpty }) of them with their voice.")
            }
        }
    }
    struct Import: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Add names and voices from another computer.",
            discussion: "Whoever has the same name is the same person. Names that you gave on this computer stay.")
        @Argument(completion: .file()) var file: String
        func run() async throws {
            try await Client.run {
                let data = try Data(contentsOf: URL(fileURLWithPath: (file as NSString).expandingTildeInPath))
                guard let people = try? JSON.decoder.decode(PeopleFile.self, from: data) else {
                    throw APIError("This is not a file with people from Aforesaid.")
                }
                let r: PeopleImport = try await Client.call("POST", "people/import", body: people)
                print("Added \(r.added). \(r.known) were known already.")
            }
        }
    }

    struct Ls: AsyncParsableCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "List everyone.")
        @OptionGroup var output: Output
        func run() async throws {
            try await Client.run {
                let all = try Client.store.peopleList()
                if output.json { try printJSON(all) } else { People.show(all) }
            }
        }
    }
    struct Rename: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Change a name in all recordings.")
        @Argument var person: String
        @Argument var name: String
        func run() async throws {
            try await Client.run {
                if name.isEmpty { throw APIError("Use unname to take a name away.") }
                People.show(try await Client.call("POST", "people/\(People.find(person).id)", body: PersonChange(name: name)))
            }
        }
    }
    struct Unname: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Take a name away.", discussion: "It stays the same person, so a new name counts in all recordings again.")
        @Argument var person: String
        func run() async throws {
            try await Client.run {
                People.show(try await Client.call("POST", "people/\(People.find(person).id)", body: PersonChange(name: "")))
            }
        }
    }
    struct Merge: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Make two into one, because they are the same person. Cannot be undone.")
        @Argument var person: String
        @Argument(help: "Who stays.") var into: String
        @Flag(help: "Do not ask.") var yes = false
        func run() async throws {
            try await Client.run {
                let a = try People.find(person), b = try People.find(into)
                guard yes || confirm("Make \(a.name ?? "no name") the same person as \(b.name ?? "no name")?") else { throw ExitCode(1) }
                People.show(try await Client.call("POST", "people/\(a.id)/merge", body: MergeRequest(into: b.id)))
            }
        }
    }
    struct Forget: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Forget a person. The recordings and their text stay.", discussion: "Names that were said aloud stay in the text.")
        @Argument var person: String
        @Flag(help: "Do not ask.") var yes = false
        func run() async throws {
            try await Client.run {
                let p = try People.find(person)
                guard yes || confirm("Forget \(p.name ?? "no name") in \(p.recordings.count) recordings?") else { throw ExitCode(1) }
                People.show(try await Client.call("DELETE", "people/\(p.id)"))
            }
        }
    }
}
