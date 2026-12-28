import AforesaidCore
import AppKit

/// What the browser page wants and only the user can answer, in a window of the app. One question at a time.
@MainActor
final class Approval {
    enum Wish: Equatable { case command(String), modelHost(String) }
    typealias Question = @MainActor (_ wish: Wish, _ answer: @escaping @MainActor (Bool) -> Void) -> Void
    typealias FolderQuestion = @MainActor (_ answer: @escaping @MainActor (URL?) -> Void) -> Void

    private let show: Question
    private let choose: FolderQuestion
    private var isAsking = false
    init(show: @escaping Question, choose: @escaping FolderQuestion) {
        self.show = show
        self.choose = choose
    }

    private func begin() throws {
        guard !isAsking else { throw APIError("Aforesaid is still asking something in another window. Answer that first.") }
        isAsking = true
    }

    /// Nil if the user chose none.
    func modelFolder(_ done: @escaping @MainActor (URL?) -> Void) throws {
        try begin()
        choose { [self] folder in
            isAsking = false
            done(folder)
        }
    }

    /// Before a command or an address from the page is kept.
    func ask(_ wish: Wish, _ done: @escaping @MainActor (Result<Void, any Error>) -> Void) throws {
        if case .command(let command) = wish, !SummaryChange(command: command).isReadable {
            throw APIError(
                "This command has characters that cannot be shown reliably. Set it in the terminal: aforesaid config --summary-command")
        }
        try begin()
        show(wish) { [self] isAllowed in
            isAsking = false
            done(
                isAllowed ? .success(()) : .failure(APIError("Nothing was changed, because it was not allowed in the window of Aforesaid."))
            )
        }
    }

    static func window(_ wish: Wish, _ answer: @escaping @MainActor (Bool) -> Void) {
        Windows.show({ isAllowed(wish) }, answer)
    }

    private static func isAllowed(_ wish: Wish) -> Bool {
        let alert = NSAlert(), text: String, use: String
        switch wish {
        case .command(let command):
            (text, use) = (command, "Use Command")
            alert.messageText = "Use this command for summaries?"
            alert.informativeText =
                "The browser page asks for it. It can do anything that you can do on this computer, and gets the text of a transcript whenever a "
                + "summary is written. Only allow what you have just entered yourself."
        case .modelHost(let host):
            (text, use) = (host, "Use Address")
            alert.messageText = "Download speech models from this address?"
            alert.informativeText =
                "The browser page asks for it. This computer then contacts that server, which sees the models you ask for. Every file is "
                + "checked before it is used. Only allow what you have just entered yourself."
        }
        // The first button answers Return, so that typing on never allows anything.
        alert.addButton(withTitle: "Don’t Use")
        alert.addButton(withTitle: use)
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 110)
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = false
        if let view = scroll.documentView as? NSTextView {
            view.string = text
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        }
        alert.accessoryView = scroll
        return alert.runModal() == .alertSecondButtonReturn
    }
}
