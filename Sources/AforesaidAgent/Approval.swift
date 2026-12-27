import AforesaidCore
import AppKit

/// Asks the user in a window of the app before a command from the browser page is kept. The page cannot answer it.
@MainActor
final class Approval {
    /// Shorter than the server waits, so that the page still hears of it.
    static let patience = 240.0
    typealias Question = @MainActor (_ command: String, _ answer: @escaping @MainActor (Bool) -> Void) -> Void

    private let show: Question
    private var isAsking = false
    init(show: @escaping Question) { self.show = show }

    func ask(_ command: String, _ done: @escaping @MainActor (Result<Void, any Error>) -> Void) throws {
        guard SummaryChange(command: command).isReadable else {
            throw APIError(
                "This command has characters that cannot be shown reliably. Set it in the terminal: aforesaid config --summary-command")
        }
        guard !isAsking else { throw APIError("Aforesaid is still asking about another command. Answer that first.") }
        isAsking = true
        show(command) { [self] isAllowed in
            isAsking = false
            done(isAllowed ? .success(()) : .failure(APIError("The command was not changed.")))
        }
    }

    /// From a run loop step of its own. A window inside a main queue block would hold up everything else, recordings included.
    static func window(_ command: String, _ answer: @escaping @MainActor (Bool) -> Void) {
        RunLoop.main.perform { MainActor.assumeIsolated { answer(isAllowed(command)) } }
    }

    private static func isAllowed(_ command: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Use this command for summaries?"
        alert.informativeText =
            "The browser page asks for it. It can do anything that you can do on this computer, and gets the text of a transcript whenever a "
            + "summary is written. Only allow what you have just entered yourself."
        // The first button answers Return, so that typing on never allows anything.
        alert.addButton(withTitle: "Don’t Use")
        alert.addButton(withTitle: "Use Command")
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 110)
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = false
        if let text = scroll.documentView as? NSTextView {
            text.string = command
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        }
        alert.accessoryView = scroll
        let timer = Timer(timeInterval: patience, repeats: false) { @Sendable _ in MainActor.assumeIsolated { NSApp.abortModal() } }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}
