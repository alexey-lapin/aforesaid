import AforesaidCore
import ArgumentParser
import Foundation

struct Config: AsyncParsableCommand {
    enum Switch: String, ExpressibleByArgument, CaseIterable { case on, off }
    static let configuration = CommandConfiguration(
        abstract: "Show or change the settings.",
        discussion: "Only what you name is changed. Which calls are recorded is set with `aforesaid auto` and `aforesaid apps`.")
    @Option(help: "Make a transcript after every recording.") var transcribe: Switch?
    @Option(help: "Show the text while a call is being recorded.") var live: Switch?
    @Option(help: "Translate new recordings into this language, such as `ru`, or `off`.") var translate: String?
    @Option(
        help: "Who writes summaries: `claude`, `codex`, `opencode`, `command` or `off`. It gets the text, and most send it to a provider.")
    var summary: String?
    @Option(help: "Your own command for summaries. It reads instructions and transcript from its input and prints Markdown.")
    var summaryCommand: String?
    @Option(help: "Write a summary after every transcript, without asking.") var summaryAuto: Switch?
    @Option(help: "What summaries should be like, in your words. Empty for nothing special.") var summaryWishes: String?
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
        // A command that is set is also the one to use.
        let tool = summary.map { $0 == "off" ? "" : $0 } ?? (summaryCommand?.isEmpty == false ? "command" : nil)
        let change = SummaryChange(tool: tool, command: summaryCommand, automatic: summaryAuto.map { $0 == .on }, wishes: summaryWishes)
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
                transcribe: transcribe.map { $0 == .on }, live: live.map { $0 == .on }, notifications: notifications.map { $0 == .on },
                translateTo: try await translateTo(), summary: summaryChange, keeping: keeping,
                openAtLogin: login.map { $0 == .on })
            request.keepingBefore = before
            let changes =
                transcribe != nil || live != nil || notifications != nil || translate != nil || summaryChange != nil || keeping != nil
                || login != nil
            let p: Preferences =
                changes ? try await Client.call("POST", "settings", body: request) : try await Client.call("GET", "settings")
            if output.json { return try printJSON(p) }
            func word(_ on: Bool) -> String { on ? "on" : "off" }
            print("transcribe     \(word(p.transcribe))")
            print("live           \(word(p.live))")
            print("translate      \(p.translateTo ?? "off")")
            print("summary        \(p.summary.tool ?? "off")\(p.summary.automatic ? ", after every transcript" : "")")
            if let command = p.summary.command { print("  command      \(command)") }
            if let wishes = p.summary.wishes { print("  wishes       \(wishes)") }
            print("notifications  \(word(p.notifications))")
            func period(_ days: Int) -> String { days == 0 ? "forever" : days == 1 ? "1 day" : "\(days) days" }
            print("keep-originals \(period(p.keeping.originals))")
            print("keep-merged    \(period(p.keeping.merged))\(p.keeping.merged == 0 ? "" : ", then only the transcript stays")")
            print("login          \(word(p.openAtLogin))")
        }
    }
}
