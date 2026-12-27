import AforesaidCore
import ArgumentParser
import Foundation

struct Translate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Translate a recording, or list the languages.",
        discussion:
            "Example: aforesaid translate latest ru. During a recording it counts from the next sentence on, afterwards for the whole transcript. "
            + "Use `off` to stop. For new recordings: aforesaid config --translate ru.")
    @Argument var recording: String?
    @Argument(help: "A language such as `ru`, or `off`.") var language: String?
    @OptionGroup var output: Output

    func run() async throws {
        try await Client.run {
            guard let recording else {
                let all: [TranslationLanguage] = try await Client.call("GET", "languages")
                if output.json { return try printJSON(all) }
                for l in all { print("\(l.id)  \(l.name)\(l.installed ? "" : "  (macOS has to download it first)")") }
                return
            }
            let m = try Client.store.find(recording), path = "recordings/\(Client.escaped(m.id))/translations"
            if let language {
                let request = TranslationRequest(to: try await Self.code(language))
                let _: [String: String] = try await Client.call("POST", path, body: request)
            }
            let t: RecordingTranslations = try await Client.call("GET", path)
            if output.json { return try printJSON(t) }
            print("translate  \(t.to ?? "off")")
            if t.left > 0 { print(t.problem ?? "\(t.left) sentences left. They are done in the background.") }
        }
    }

    /// Empty for off. Knows the names of the languages too.
    static func code(_ language: String) async throws -> String {
        if language == "off" { return "" }
        let all: [TranslationLanguage] = try await Client.call("GET", "languages")
        guard let one = all.first(where: { $0.id == language.lowercased() || $0.name.lowercased() == language.lowercased() }) else {
            throw APIError("macOS cannot translate into \(language). See: aforesaid translate")
        }
        if !one.installed { note("macOS has to download \(one.name) first: System Settings > General > Language & Region.") }
        return one.id
    }
}
