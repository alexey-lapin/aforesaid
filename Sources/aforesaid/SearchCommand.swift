import AforesaidCore
import ArgumentParser
import Foundation

struct Search: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Find what was said.",
        discussion: """
            Finds sentences that have all the words, also in other forms: "встреча" finds "встречу", "decide" finds "decided". An exact phrase \
            comes first, then the newest. Listen to a moment with: aforesaid open ID --at TIME
            """)
    @Argument(help: "One or more words.") var words: [String] = []
    @Option(help: "Only what this person said. `you` is yourself.") var person: String?
    @Option(help: "Only in this recording.") var recording: String?
    @Option(help: "Only from this day on, such as 2026-12-01.") var since: Day?
    @Option(help: "Only until this day, with it.") var until: Day?
    @Option(help: "The most sentences to show, up to 500.") var limit = 50
    @Flag(help: "First build the index again. It is made from the recordings, so nothing is lost.") var rebuild = false
    @OptionGroup var output: Output

    struct Day: ExpressibleByArgument {
        var start: Date
        init?(argument: String) {
            guard let day = try? Date(argument, strategy: .iso8601.year().month().day()) else { return nil }
            // That was midnight in Greenwich.
            var greenwich = Calendar(identifier: .gregorian)
            greenwich.timeZone = .gmt
            guard let start = Calendar.current.date(from: greenwich.dateComponents([.year, .month, .day], from: day)) else { return nil }
            self.start = start
        }
        var end: Date { Calendar.current.date(byAdding: .day, value: 1, to: start)! }
    }
    func validate() throws {
        if words.isEmpty, !rebuild { throw ValidationError("Say what to look for.") }
    }

    func run() async throws {
        try await Client.run {
            if rebuild { let _: [String: String] = try await Client.call("POST", "search/rebuild") }
            if words.isEmpty { return }
            let request = SearchRequest(
                text: words.joined(separator: " "), person: person, recording: try recording.map { try Client.store.find($0).id },
                from: since?.start, to: until?.end, limit: limit)
            let r: SearchResult = try await Client.call("POST", "search", body: request)
            if output.json { return try printJSON(r) }
            var last: String?
            for h in r.hits {
                if h.recording != last {
                    print(
                        "\(last == nil ? "" : "\n")\(h.title) · \(h.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(h.recording)"
                    )
                }
                last = h.recording
                print("  \(Transcript.clock(h.start))  \(h.speaker): \(h.text)")
            }
            if r.hits.isEmpty { note("Nothing was found.") }
            if r.more { note("There is more. Add words, or use --limit.") }
            if r.left > 0 { note("\(r.left) recordings are not in the index yet.") }
        }
    }
}
