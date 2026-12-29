import AforesaidCore
import AppKit
import UniformTypeIdentifiers

/// The icon in the menu bar. It only shows the controller's state and passes clicks on.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    private let controller: Controller
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var shown = ""

    private let page: () throws -> URL

    init(controller: Controller, page: @escaping () throws -> URL) {
        self.controller = controller
        self.page = page
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        update()
    }

    func update() {
        let s = controller.status
        let symbol: String? =
            switch s.state {
            case .waiting, .off: nil
            case .starting: "record.circle"
            case .recording: "record.circle.fill"
            case .paused: "pause.circle.fill"
            }
        let text = headline(s)
        let warning = !s.problems.isEmpty
        item.button?.toolTip = "Aforesaid: \(text)"
        guard shown != "\(s.state) \(warning)" else { return }
        shown = "\(s.state) \(warning)"
        let image = symbol.map { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } ?? MenuIcon.mark(off: s.state == .off)
        image?.accessibilityDescription = "Aforesaid: \(text)"
        let red = image?.withSymbolConfiguration(.init(paletteColors: [.systemRed]))
        item.button?.image = s.state == .recording ? red : image
        item.button?.image?.isTemplate = s.state != .recording
        item.button?.title = warning ? " !" : ""
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = controller.status
        func label(_ text: String) {
            let i = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            i.isEnabled = false
            menu.addItem(i)
        }
        func add(_ text: String, _ action: Selector, on: Bool = false) {
            let i = NSMenuItem(title: text, action: action, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            i.representedObject = s.recording?.id  // the menu may stay open while another recording begins
            menu.addItem(i)
        }
        label(headline(s))
        for p in s.problems.suffix(3) { label("⚠︎ " + (p.count > 90 ? p.prefix(90) + "…" : p)) }
        menu.addItem(.separator())
        if s.recording == nil {
            for app in s.calls {
                add("Record \(app.name) Call", #selector(startApp))
                menu.items.last?.representedObject = app.id
            }
            if !s.calls.contains(where: \.automatic) {
                let chosen = s.apps.filter(\.automatic)
                add(chosen.isEmpty ? "Record Microphone" : "Record You and \(chosen.map(\.name).formatted())", #selector(start))
                menu.items.last?.representedObject = Set(chosen.map(\.id))
            }
        } else {
            add("Stop Recording", #selector(stop))
            s.state == .paused ? add("Resume", #selector(resume)) : add("Pause", #selector(pause))
            add("Stop and Delete…", #selector(discardFromMenu))
        }
        menu.addItem(.separator())
        add("Record Calls Automatically", #selector(toggle(_:)), on: s.automatic)
        let apps = NSMenu()
        apps.autoenablesItems = false
        for app in s.apps {
            let i = NSMenuItem(title: app.name, action: #selector(toggleApp), keyEquivalent: "")
            i.target = self
            i.representedObject = app.id
            i.state = app.automatic ? .on : .off
            apps.addItem(i)
        }
        apps.addItem(.separator())
        let more = NSMenuItem(title: "Add App…", action: #selector(addApp), keyEquivalent: "")
        more.target = self
        apps.addItem(more)
        let parent = NSMenuItem(title: "Calls to Record", action: nil, keyEquivalent: "")
        parent.submenu = apps
        menu.addItem(parent)
        if s.automatic {
            if s.suspendedUntil == nil {
                add("Turn Off Until Tomorrow", #selector(suspend))
            } else {
                add("Turn On Again", #selector(unsuspend))
            }
        }
        menu.addItem(.separator())
        let percent = s.work.progress.map { ", \(Int($0 * 100))%" } ?? ""
        if let id = s.work.recording {
            let title = (try? controller.store.find(id))?.title ?? id
            label("Transcribing \(title)" + percent)
        }
        switch s.work.models {
        case .ready:
            if !s.work.downloading.isEmpty {
                label("Downloading \(ModelSet.parakeet.name)" + percent)
            }
        case .downloading: label("Downloading speech models" + percent)
        case .waiting: label("The speech models are downloaded next")
        case .missing: add("Download Speech Models (\(ModelSet.size))", #selector(download))
        }
        if let problem = s.work.problem { label("⚠︎ " + problem.prefix(90)) }
        add("Show Recordings", #selector(openPage))
        if let last = controller.latestTranscript {
            add("Open Latest Transcript", #selector(openTranscript))
            menu.items.last?.representedObject = last
        }
        add("Open Recordings Folder", #selector(openFolder))
        add("Open at Login", #selector(toggleLogin(_:)), on: controller.preferences.openAtLogin)
        menu.addItem(.separator())
        add("About Aforesaid", #selector(about))
        add("Quit Aforesaid", #selector(quit))
    }

    private func headline(_ s: AgentStatus) -> String {
        switch s.state {
        case .starting: return "Starting to record"
        case .recording, .paused:
            let minutes = Int(Date().timeIntervalSince(s.recording?.startedAt ?? Date()) / 60)
            return "\(s.state == .paused ? "Paused" : "Recording"): \(s.recording?.title ?? ""), \(minutes) min"
        case .waiting, .off:
            if !s.calls.isEmpty { return "\(s.calls.map(\.name).joined(separator: ", ")): in a call, not recording" }
            if s.state == .waiting { return "Waiting for a call" }
            guard s.automatic else { return "Automatic recording is off" }
            guard let until = s.suspendedUntil else { return "No app is chosen for automatic recording" }
            return "Automatic recording is off until \(until.formatted(date: .abbreviated, time: .shortened))"
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { alert("That did not work", error.localizedDescription) }
        update()
    }

    @discardableResult
    private func alert(_ title: String, _ text: String, _ buttons: [String] = ["OK"]) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        NSApp.activate()
        return a.runModal() == .alertFirstButtonReturn
    }

    // What the menu said when it was opened counts, not what has changed since.
    @objc private func start(_ sender: NSMenuItem) {
        attempt { _ = try controller.start(.init(chosen: sender.representedObject as? Set<String>)) }
    }
    @objc private func startApp(_ sender: NSMenuItem) {
        attempt { if let id = sender.representedObject as? String { _ = try controller.start(.init(app: id, inCall: true)) } }
    }
    @objc private func stop(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        controller.stop(id) { [self] in if case .failure(let e) = $0 { alert("Nothing was stopped", e.localizedDescription) } }
    }
    @objc private func pause(_ sender: NSMenuItem) { setPaused(sender, true) }
    @objc private func resume(_ sender: NSMenuItem) { setPaused(sender, false) }
    private func setPaused(_ sender: NSMenuItem, _ paused: Bool) {
        attempt { if let id = sender.representedObject as? String { try controller.setPaused(id, paused) } }
    }
    @objc private func discardFromMenu(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { discard(id) } }
    func discard(_ id: String) {
        guard alert("Stop and delete this recording?", "The audio of \(id) is removed for good.", ["Delete", "Keep Recording"]) else {
            return
        }
        // It may have ended while the question was open. The controller then refuses.
        controller.stop(id, discard: true) { [self] in if case .failure(let e) = $0 { alert("Nothing was deleted", e.localizedDescription) }
        }
    }
    // What the user saw when clicking counts, even if a command changed it since.
    @objc private func toggle(_ sender: NSMenuItem) { attempt { try controller.setAutomatic(.init(on: sender.state != .on)) } }
    @objc private func suspend() {
        attempt { try controller.setAutomatic(.init(on: false, until: Settings.startOfTomorrow(after: Date()))) }
    }
    @objc private func unsuspend() { attempt { try controller.setAutomatic(.init(on: true)) } }
    @objc private func toggleApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        attempt { try controller.setApp(.init(id: id, automatic: sender.state != .on)) }
    }
    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.message =
            "With most apps, a call is noticed when the app uses the microphone and plays sound at the same time. A browser is recorded with all its tabs."
        panel.prompt = "Add"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt {
            guard let id = Bundle(url: url)?.bundleIdentifier else { throw APIError("This app has no bundle ID.") }
            try controller.setApp(.init(id: id, automatic: true, name: url.deletingPathExtension().lastPathComponent))
        }
    }
    @objc private func download() { attempt { try controller.downloadModels() } }
    @objc private func openTranscript(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        controller.jobs.refreshCopy(id) { [self] copy in attempt { NSWorkspace.shared.open(try copy.get()) } }
    }
    @objc private func openPage() { attempt { NSWorkspace.shared.open(try page()) } }
    @objc private func openFolder() { NSWorkspace.shared.open(controller.store.recordings) }
    @objc private func toggleLogin(_ sender: NSMenuItem) {
        attempt { try controller.setPreferences(.init(openAtLogin: sender.state != .on)) }
    }
    /// Name, icon and version come from the app itself.
    @objc private func about() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(
                string: "Records calls and writes them down, on this computer.",
                attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor])
        ])
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
