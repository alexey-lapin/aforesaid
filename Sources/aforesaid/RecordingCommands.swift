import AforesaidCore
import AppKit
import ArgumentParser
import Foundation

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List recordings, newest first.")
    @OptionGroup var output: Output
    @Option(help: "How many to show.") var limit = 20
    func run() async throws {
        try await Client.run {
            let all = Array(try Client.store.list().prefix(max(limit, 0)))
            if output.json { return try printJSON(all) }
            if all.isEmpty { print("No recordings yet.") }
            for m in all {
                let time = m.state == .recording ? "now" : length(m.seconds ?? 0)
                print("\(m.id)  \(time)\(m.state == .interrupted ? "  interrupted" : "")\(m.warnings.isEmpty ? "" : "  !")")
            }
        }
    }
}

struct Show: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show a recording's details: times, sound, problems.")
    @Argument var recording: String
    @OptionGroup var output: Output
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            if output.json { return try printJSON(m) }
            print(
                "\(m.title)\n\(m.startedAt.formatted(date: .complete, time: .standard)), \(m.state == .recording ? "still recording" : length(m.seconds ?? 0))"
            )
            if m.state != .recording {
                if let why = m.stoppedBecause { print("Ended because \(why).") }
                if m.state == .recorded {
                    print("Sound from you: \(m.heardMic ? "yes" : "no"). From the others: \(m.heardRemote ? "yes" : "no").")
                }
            }
            for w in m.warnings { print("Problem: \(w)") }
            if let t = m.transcript {
                print("Transcript: \(t.state.text)\(t.problem.map { ". \($0)" } ?? "")")
            }
            if let gone = m.originalsDeletedAt {
                print(
                    "The \(m.audioDeletedAt == nil ? "original sound" : "sound") was deleted on \(gone.formatted(date: .long, time: .omitted)). No new transcript can be made."
                )
            }
            let kept = [m.keepOriginals == true ? "original" : nil, m.keepMerged == true ? "merged" : nil].compactMap(\.self)
            if !kept.isEmpty, m.audioDeletedAt == nil { print("The \(kept.joined(separator: " and ")) sound is kept for good.") }
            print(Client.store.folder(m.id).path)
        }
    }
}

struct Tail: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Follow the live text of the current recording.",
        discussion: "Prints each sentence once it is finished. With --json, one object per line for every change, as it happens.")
    @Flag(help: "Print JSON.") var json = false
    func run() async throws {
        try await Client.run {
            let status: AgentStatus = try await Client.call("GET", "status")
            guard let m = status.recording else { throw APIError("Nothing is being recorded.") }
            if status.live == .missing { throw APIError("The speech models are missing. Get them with: aforesaid models download") }
            var last: Transcript.Line?, printed: Set<Int> = []
            func show(_ part: LiveSegment) {
                guard part.state == .done else { return }
                for l in part.lines {
                    if last?.speaker != l.speaker || last?.track != l.track {
                        // A name can be given at any time. The live text read from the file can lack the newest speaker, who has no name then.
                        let names = (try? Client.store.names(m.id, nil)) ?? [:]
                        print("\n\(Transcript.name(l.speaker, names)) · \(Transcript.clock(l.start))")
                    }
                    print(l.text)
                    last = l
                }
                fflush(stdout)
            }
            try await Client.follow("recordings/\(m.id)/live/events") { name, data in
                if json {
                    print(#"{"event":"\#(name)","data":\#(String(decoding: data, as: UTF8.self))}"#)
                    fflush(stdout)
                } else if name == "all" {
                    // After an interruption everything comes again.
                    for part in try JSON.decoder.decode(LiveText.self, from: data).segments
                    where (part.lines.first?.start ?? 0) > (last?.start ?? -1) {
                        show(part)
                    }
                } else if name == "translated" {
                    // It comes a moment after its sentence, which may no longer be the last one. The mark tells them apart.
                    for (line, t) in try JSON.decoder.decode([Int: LineTranslation].self, from: data).sorted(by: { $0.key < $1.key })
                    where printed.insert(line).inserted {
                        print("  > \(t.text)")
                    }
                    fflush(stdout)
                } else if name == "segment" {
                    show(try JSON.decoder.decode(LiveSegment.self, from: data))
                }
            }
        }
    }
}

struct Read: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "transcript", abstract: "Print a recording's transcript.")
    @Argument var recording = "latest"
    @OptionGroup var output: Output
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            guard let revision = Client.store.transcripts(m.id).last else {
                throw APIError("\(m.id) has no transcript yet (\(m.transcript?.state.text ?? "not requested")).")
            }
            let t = try Client.store.transcript(m.id, revision)
            let names = try Client.store.names(m.id, revision), translations = try Client.store.translations(m.id, t)
            if output.json {
                try printJSON(NamedTranscript(transcript: t, names: names, translations: translations))
            } else {
                print(t.markdown(m, names, translations), terminator: "")
            }
        }
    }
}

/// The transcript as it is stored, who its speakers are, and its translation by line.
private struct NamedTranscript: Encodable {
    var transcript: Transcript
    var names: [String: String]
    var translations: [Int: String]
    enum Keys: CodingKey { case names, translations }
    func encode(to encoder: any Encoder) throws {
        try transcript.encode(to: encoder)
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(names, forKey: .names)
        if !translations.isEmpty { try c.encode(translations, forKey: .translations) }
    }
}

struct Transcribe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Make a new transcript of a recording. Older ones are kept.")
    @Argument var recording = "latest"
    @Flag(help: "Stop making it instead.") var cancel = false
    @Option(help: "Who writes down the others this time. Without it, the settings decide.") var speech: SpeechChoice?
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            let path = "recordings/\(Client.escaped(m.id))/"
            if cancel { return describe(try await Client.call("POST", path + "cancel")) }
            describe(try await Client.call("POST", path + "transcribe", body: TranscribeRequest(speech: speech)))
        }
    }
}

struct Web: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Open the browser page with all recordings.")
    @Flag(help: "Print the address instead. It works once, within a minute.") var print = false
    func run() async throws {
        try await Client.run {
            let link: PageLink = try await Client.call("POST", "page")
            if print { return Swift.print(link.url) }
            NSWorkspace.shared.open(URL(string: link.url)!)
        }
    }
}

struct Rename: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Give a recording another title.")
    @Argument var recording: String
    @Argument var title: String
    func run() async throws {
        try await Client.run {
            let m = try await changeRecording(recording, RecordingChange(title: title))
            print("\(m.id) is now called \(m.title)")
        }
    }
}

struct Keep: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Keep a recording's sound for good, or no longer.",
        discussion: "Sound that is older than the period in `aforesaid config` goes about a day after you turn this off.")
    @Argument var recording: String
    @Option(help: "Keep the original tracks.") var originals: Config.Switch?
    @Option(help: "Keep the merged sound.") var merged: Config.Switch?
    func validate() throws {
        if originals == nil, merged == nil { throw ValidationError("Say what to keep: --originals on, --merged on, or both.") }
    }
    func run() async throws {
        try await Client.run {
            let m = try await changeRecording(
                recording, RecordingChange(keepOriginals: originals.map { $0 == .on }, keepMerged: merged.map { $0 == .on }))
            func word(_ on: Bool?) -> String { on == true ? "kept for good" : "deleted when old" }
            print("originals  \(word(m.keepOriginals))\nmerged     \(word(m.keepMerged))")
        }
    }
}

private func changeRecording(_ name: String, _ change: RecordingChange) async throws -> Recording {
    let id = try Client.store.find(name).id
    return try await Client.call("POST", "recordings/\(Client.escaped(id))", body: change)
}

struct Open: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Open a recording's folder in Finder, or the browser page at a moment.",
        discussion: "Example: aforesaid open latest --at 12:05")
    @Argument var recording = "latest"
    @Option(help: "Seconds, or a time such as 12:05 or 1:02:03, from the start.") var at: Moment?
    struct Moment: ExpressibleByArgument {
        var seconds: Int
        init?(argument: String) {
            let parts = argument.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
            seconds = parts.reduce(0) { $0 * 60 + $1! }
        }
    }
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            guard let at else { return _ = NSWorkspace.shared.open(Client.store.folder(m.id)) }
            let link: PageLink = try await Client.call("POST", "page")
            guard var page = URLComponents(string: link.url) else { throw APIError("Aforesaid gave an unexpected answer.") }
            page.path = "/recordings/\(m.id)"
            page.queryItems = [.init(name: "at", value: "\(at.seconds)")]
            NSWorkspace.shared.open(page.url!)
        }
    }
}

struct Delete: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Delete a recording and its audio for good.")
    @Argument var recording: String
    @Flag(help: "Do not ask.") var yes = false
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            guard yes || confirm("Delete \(m.id), \(length(m.seconds ?? 0))?") else { throw ExitCode(1) }
            let _: [String: String] = try await Client.call(
                "DELETE", "recordings/\(Client.escaped(m.id))")
            print("Deleted \(m.id)")
        }
    }
}
