import AforesaidCore
import ArgumentParser
import Foundation

struct Doctor: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check whether recording works, with a short silent test sound.")
    @OptionGroup var output: Output

    struct Report: Codable {
        var recording: [Check]
        /// Whether what is missing matters, because transcripts are wanted.
        var needsModels: Bool
        var storage: StorageUse

        func isMissed(_ m: StorageUse.Model) -> Bool { needsModels && !m.isOptional && m.state != .installed }
        var problems: Int { recording.count { !$0.ok } + storage.models.count(where: isMissed) }
    }

    func run() async throws {
        try await Client.run {
            if !output.json { note("Checking. Please answer any permission question from macOS.\n") }
            var recording = try await Client.call("POST", "check", timeout: 300, as: [Check].self)
            if let app = Client.bundle, getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 {
                recording.append(
                    Check("Download lock", false, "macOS marks this app as downloaded, which can stop the microphone from working."))
            }
            let settings: Preferences = try await Client.call("GET", "settings")
            let report = Report(recording: recording, needsModels: settings.transcribe, storage: Client.store.use())
            if output.json { try printJSON(report) } else { show(report) }
            if report.problems > 0 { throw ExitCode(1) }
        }
    }

    private func show(_ r: Report) {
        let use = r.storage
        let width = (r.recording.map(\.name) + use.models.map(\.name)).map(\.count).max() ?? 0
        func row(_ mark: Mark, _ name: String, _ detail: String) {
            print("  \(mark.text) \(name.padding(toLength: width, withPad: " ", startingAt: 0))  \(detail)")
        }
        func folder(_ path: String) { print("    \(Style.dim.on((path as NSString).abbreviatingWithTildeInPath))") }

        print(Style.bold.on("Recording"))
        for c in r.recording { row(c.ok ? .good : .bad, c.name, c.detail) }

        print("\n" + Style.bold.on("Speech models"))
        for m in use.models {
            let mark: Mark = m.state == .installed ? .good : r.isMissed(m) ? .bad : .none
            row(mark, m.name, "\(m.purpose) \(Style.dim.on("(\(modelState(m)))"))")
        }
        folder(use.modelsFolder)
        if use.models.contains(where: r.isMissed) { print("    Get them with: aforesaid models download") }

        print("\n" + Style.bold.on("Recordings"))
        print("    \(use.recordings) kept, sound \(size(use.soundBytes)), text \(size(use.textBytes))")
        folder(use.recordingsFolder)

        print("")
        if r.problems == 0 {
            print(Style.green.on("Everything works."))
        } else if r.recording.allSatisfy(\.ok) {
            print(Style.red.on("Recording works, but transcripts need the missing models."))
        } else {
            print(Style.red.on("Recording may not work. See the lines with ✗."))
        }
    }
}

private enum Mark {
    case good, bad, none
    var text: String {
        switch self {
        case .good: Style.green.on("✓")
        case .bad: Style.red.on("✗")
        case .none: Style.dim.on("–")
        }
    }
}

/// Only in a terminal, so that a file or another program gets plain text.
private enum Style: Int {
    case bold = 1, dim = 2, red = 31, green = 32
    private static let isUsed =
        isatty(STDOUT_FILENO) == 1 && (ProcessInfo.processInfo.environment["NO_COLOR"] ?? "").isEmpty
        && ProcessInfo.processInfo.environment["TERM"] != "dumb"
    func on(_ text: String) -> String { Self.isUsed ? "\u{1B}[\(rawValue)m\(text)\u{1B}[0m" : text }
}
