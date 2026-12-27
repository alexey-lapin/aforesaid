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
            if let gone = m.audioDeletedAt {
                print("The sound was deleted on \(gone.formatted(date: .long, time: .omitted)). No new transcript can be made.")
            }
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
            var last: Transcript.Line?
            func show(_ part: LiveSegment) {
                guard part.state == .done else { return }
                for l in part.lines {
                    if last?.speaker != l.speaker || last?.track != l.track {
                        print("\n\(Transcript.name(l.speaker)) · \(Transcript.clock(l.start))")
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
            if output.json { try printJSON(t) } else { print(t.markdown(m), terminator: "") }
        }
    }
}

struct Transcribe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Make a new transcript of a recording. Older ones are kept.")
    @Argument var recording = "latest"
    @Flag(help: "Stop making it instead.") var cancel = false
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            let path =
                "recordings/\(m.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)/\(cancel ? "cancel" : "transcribe")"
            describe(try await Client.call("POST", path))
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

struct Open: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Open a recording's folder in Finder.")
    @Argument var recording = "latest"
    func run() async throws { try await Client.run { NSWorkspace.shared.open(Client.store.folder(try Client.store.find(recording).id)) } }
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
                "DELETE", "recordings/\(m.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)")
            print("Deleted \(m.id)")
        }
    }
}
