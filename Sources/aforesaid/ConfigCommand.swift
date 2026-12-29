import AforesaidCore
import ArgumentParser
import Foundation

extension SpeechChoice: ExpressibleByArgument {}

struct Config: AsyncParsableCommand {
    enum Switch: String, ExpressibleByArgument, CaseIterable { case on, off }
    static let configuration = CommandConfiguration(
        abstract: "Show or change the settings.",
        discussion: "Only what you name is changed. Which calls are recorded is set with `aforesaid auto` and `aforesaid apps`.")
    @Option(help: "Make a transcript after every recording.") var transcribe: Switch?
    @Option(
        help:
            "Which model writes the others after a call. `automatic` takes Parakeet for groups that speak mostly English, if it is installed."
    )
    var speech: SpeechChoice?
    @Option(
        help: "Download models from this https address, which has the same paths as Hugging Face, or `standard` for Hugging Face itself.")
    var modelHost: String?
    @Option(help: "Show the text while a call is being recorded.") var live: Switch?
    @Option(help: "Translate new recordings into this language, such as `ru`, or `off`.") var translate: String?
    @Option(help: "The command that writes summaries, or `off`. It reads instructions and transcript from its input and prints Markdown.")
    var summaryCommand: String?
    @Option(help: "Write a summary after every transcript, without asking.") var summaryAuto: Switch?
    @Option(help: "What a summary should be like, or `standard` for what Aforesaid asks for by itself.") var summaryInstructions: String?
    @Option(help: "Let the summary also give the recording a title, unless you gave it one.") var summaryTitle: Switch?
    @Option(help: "What such a title should be like, or `standard` for a few words about the topic.") var titleRules: String?
    @Option(help: "Show notifications.") var notifications: Switch?
    @Option(help: "Days to keep the original sound of transcribed recordings, 1 to 3650, or `forever`. The merged sound stays longer.")
    var keepOriginals: Period?
    @Option(help: "Days to keep the merged sound, 1 to 3650, or `forever`. Never shorter than the originals. Transcripts always stay.")
    var keepMerged: Period?
    @Option(help: "Open Aforesaid when you log in.") var login: Switch?
    @OptionGroup var output: Output

    struct Period: ExpressibleByArgument {
        var days: Int
        init?(argument: String) {
            guard let days = argument == "forever" ? 0 : Int(argument), argument == "forever" || days > 0, Keeping.range.contains(days)
            else {
                return nil
            }
            self.days = days
        }
    }
    private var summaryChange: SummaryChange? {
        let change = SummaryChange(
            command: summaryCommand == "off" ? "" : summaryCommand, automatic: summaryAuto.map { $0 == .on },
            instructions: summaryInstructions == "standard" ? "" : summaryInstructions, title: summaryTitle.map { $0 == .on },
            titleRules: titleRules == "standard" ? "" : titleRules)
        return change == SummaryChange() ? nil : change
    }
    private func translateTo() async throws -> String? {
        guard let translate else { return nil }
        return try await Translate.code(translate)
    }
    func run() async throws {
        try await Client.run {
            var keeping: Keeping?, before: Keeping?
            if keepOriginals != nil || keepMerged != nil {
                let now: Preferences = try await Client.call("GET", "settings")
                before = now.keeping
                keeping = Keeping(
                    originals: keepOriginals?.days ?? now.keeping.originals, merged: keepMerged?.days ?? now.keeping.merged)
            }
            var request = PreferencesRequest(
                transcribe: transcribe.map { $0 == .on }, speech: speech, modelHost: modelHost == "standard" ? "" : modelHost,
                live: live.map { $0 == .on },
                notifications: notifications.map { $0 == .on },
                translateTo: try await translateTo(), summary: summaryChange, keeping: keeping,
                openAtLogin: login.map { $0 == .on })
            request.keepingBefore = before
            let changes =
                transcribe != nil || speech != nil || modelHost != nil || live != nil || notifications != nil || translate != nil
                || summaryChange != nil
                || keeping != nil
                || login != nil
            let p: Preferences =
                changes ? try await Client.call("POST", "settings", body: request) : try await Client.call("GET", "settings")
            if output.json { return try printJSON(p) }
            func word(_ on: Bool) -> String { on ? "on" : "off" }
            print("transcribe     \(word(p.transcribe))")
            print("speech         \(p.speech.rawValue)")
            print("model-host     \(p.modelHost ?? ModelSet.standardHost)")
            print("live           \(word(p.live))")
            print("translate      \(p.translateTo ?? "off")")
            print("summary        \(p.summary.command == nil ? "off" : p.summary.automatic ? "after every transcript" : "when asked")")
            if let command = p.summary.command { print("  command      \(command)") }
            if let text = p.summary.instructions { print("  instructions \(text)") }
            print("  title        \(word(p.summary.title == true))")
            if let text = p.summary.titleRules { print("  title-rules  \(text)") }
            print("notifications  \(word(p.notifications))")
            func period(_ days: Int) -> String { days == 0 ? "forever" : days == 1 ? "1 day" : "\(days) days" }
            print("keep-originals \(period(p.keeping.originals))")
            print("keep-merged    \(period(p.keeping.merged))\(p.keeping.merged == 0 ? "" : ", then only the transcript stays")")
            print("login          \(word(p.openAtLogin))")
        }
    }
}
