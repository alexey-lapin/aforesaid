import AppKit

/// Windows of the app that the browser page asks for, and that only the user can answer.
@MainActor
enum Windows {
    /// Shorter than the server waits, so that the page still hears of it.
    static let patience = 240.0

    /// From a run loop step of its own. A window inside a main queue block would hold up everything else, recordings included.
    static func show<T: Sendable>(_ window: @escaping @MainActor () -> T, _ answer: @escaping @MainActor (T) -> Void) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                let timer = Timer(timeInterval: patience, repeats: false) { @Sendable _ in MainActor.assumeIsolated { NSApp.abortModal() } }
                RunLoop.main.add(timer, forMode: .modalPanel)
                NSApp.activate()
                let result = window()
                timer.invalidate()
                answer(result)
            }
        }
    }

    static func chooseModelFolder(_ answer: @escaping @MainActor (URL?) -> Void) {
        show(
            {
                let panel = NSOpenPanel()
                panel.message = "Choose a folder with the speech models, for example the models folder of another computer."
                panel.prompt = "Add Models"
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                return panel.runModal() == .OK ? panel.url : nil
            }, answer)
    }
}
