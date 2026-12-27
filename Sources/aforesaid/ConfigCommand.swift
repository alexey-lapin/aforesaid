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
    @Option(help: "Show notifications.") var notifications: Switch?
    @Option(help: "Days to keep the sound of transcribed recordings, 1 to 3650, or `forever`. Transcripts always stay.") var keepAudio:
        String?
    @Option(help: "Open Aforesaid when you log in.") var login: Switch?
    @OptionGroup var output: Output

    private var days: Int? { keepAudio.flatMap { $0 == "forever" ? 0 : Int($0) } }
    func validate() throws {
        guard keepAudio == nil || keepAudio == "forever" || (days.map { (1...3650).contains($0) } ?? false) else {
            throw ValidationError("--keep-audio needs 1 to 3650 days, or forever.")
        }
    }
    func run() async throws {
        try await Client.run {
            let request = PreferencesRequest(
                transcribe: transcribe.map { $0 == .on }, live: live.map { $0 == .on }, notifications: notifications.map { $0 == .on },
                keepAudioDays: days,
                openAtLogin: login.map { $0 == .on })
            let changes = transcribe != nil || live != nil || notifications != nil || keepAudio != nil || login != nil
            let p: Preferences =
                changes ? try await Client.call("POST", "settings", body: request) : try await Client.call("GET", "settings")
            if output.json { return try printJSON(p) }
            func word(_ on: Bool) -> String { on ? "on" : "off" }
            print("transcribe     \(word(p.transcribe))")
            print("live           \(word(p.live))")
            print("notifications  \(word(p.notifications))")
            print("keep-audio     \(p.keepAudioDays == 0 ? "forever" : "\(p.keepAudioDays) days, then only the transcript stays")")
            print("login          \(word(p.openAtLogin))")
        }
    }
}
