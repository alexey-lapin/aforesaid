import AforesaidCore
import ArgumentParser
import Foundation

struct ReadSummary: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "summary", abstract: "Print a recording's summary.")
    @Argument var recording = "latest"
    @OptionGroup var output: Output
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording)
            guard let s = try Client.store.summary(m.id) else {
                throw APIError("\(m.id) has no summary. Make one with: aforesaid summarize \(m.id)")
            }
            if output.json { return try printJSON(s) }
            try Self.show(s, m)
        }
    }

    static func show(_ s: Summary, _ m: Recording) throws {
        if s.state == .queued { note("A summary is being written.") }
        if s.state == .failed { note("No new summary: \(s.problem ?? "it failed.")") }
        guard let text = s.text else { throw ExitCode(s.state == .queued ? 0 : 1) }
        if s.revision != m.transcript?.revision { note("Made from an older transcript.") }
        print(text)
    }
}

struct Summarize: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Have a summary written, and print it.",
        discussion:
            "The command from `aforesaid config --summary-command` gets the transcript. Most programs send it to a provider. With --input the summary "
            + "comes from the standard input instead, and nothing is sent anywhere.")
    @Argument var recording = "latest"
    @Flag(help: "Save the Markdown from the standard input as the summary.") var input = false
    @Flag(help: "Stop writing it.") var cancel = false
    @Flag(help: "Do not wait for it.") var background = false
    func validate() throws {
        if input, cancel { throw ValidationError("Use either --input or --cancel.") }
    }
    func run() async throws {
        try await Client.run {
            let m = try Client.store.find(recording), path = "recordings/\(Client.escaped(m.id))/summary"
            if cancel {
                let _: Summary? = try await Client.call("POST", path + "/cancel")
                return
            }
            if input {
                let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
                let _: Summary? = try await Client.call("POST", path, body: SummaryRequest(text: text))
                return
            }
            var s: Summary? = try await Client.call("POST", path)
            while s?.state == .queued, !background {
                try await Task.sleep(for: .milliseconds(500))
                s = try await Client.call("GET", path)
            }
            guard let s, !background else { return }
            if s.state == .failed { throw APIError(s.problem ?? "No summary was made.") }
            try ReadSummary.show(s, Client.store.find(m.id))
        }
    }
}
