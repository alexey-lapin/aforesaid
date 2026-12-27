import Foundation
import OSLog

/// What the app did, for finding out later why something went wrong. Never names, titles, file names or anything that was
/// said. To read it: `log show --last 1d --info --predicate 'subsystem == "app.aforesaid"'`
enum Log {
    static let calls = Logger(subsystem: "app.aforesaid", category: "calls")
    static let sound = Logger(subsystem: "app.aforesaid", category: "sound")
    static let transcripts = Logger(subsystem: "app.aforesaid", category: "transcripts")
    static let summaries = Logger(subsystem: "app.aforesaid", category: "summaries")
    static let translation = Logger(subsystem: "app.aforesaid", category: "translation")
    static let server = Logger(subsystem: "app.aforesaid", category: "server")

    /// Error texts can contain file names, so only the kind of error is logged.
    static func kind(_ error: any Error) -> String { "\(type(of: error)) \((error as NSError).domain) \((error as NSError).code)" }
}

/// For steps whose failure changes nothing that matters. It is still logged, unlike with `try?`.
@discardableResult
func attempt<T>(_ log: Logger, _ what: StaticString, _ work: () throws -> T) -> T? {
    do { return try work() } catch {
        log.error("\(what.description, privacy: .public) failed: \(Log.kind(error), privacy: .public)")
        return nil
    }
}
