import AVFoundation
import AforesaidCore
import AppKit
import UserNotifications

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data(("Aforesaid: " + text + "\n").utf8))
    exit(1)
}

/// Quits from a run loop step of its own. Quitting inside a main queue block would wait forever for the recording to be
/// saved, because saving finishes on the main queue too.
func quitApp() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }

private extension Timer {
    func fireInModalModes() {
        RunLoop.main.add(self, forMode: .common)
        RunLoop.main.add(self, forMode: .modalPanel)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var controller: Controller!
    private var server: Server!
    private var menu: MenuBar!
    private var timer: Timer?
    private var signals: [DispatchSourceSignal] = []
    private var lock: Int32 = -1
    private var leaving = false

    func applicationDidFinishLaunching(_: Notification) {
        // Started from a terminal, macOS would use the terminal's permissions and could record pure silence.
        guard ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"]?.hasPrefix("application.") == true else {
            fail("start this with `aforesaid launch`, not directly.")
        }
        let store = Store.standard
        do {
            try store.prepare()
            // Two agents would fight over the same recordings.
            lock = open(store.lockFile.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { fail("it is already running.") }
            controller = try Controller(store: store)
            server = try Server(controller: controller, files: WebFiles(Bundle.main.resourceURL?.appendingPathComponent("web")))
        } catch {
            NSApp.activate()
            let a = NSAlert(error: error)
            a.runModal()
            fail(error.localizedDescription)
        }
        menu = MenuBar(controller: controller) { [unowned self] in try server.pageLink() }
        controller.onChange = { [weak self] in self?.menu.update() }
        Words.askForRussian()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: "recording",
                actions: [
                    UNNotificationAction(identifier: "stop", title: "Stop"),
                    UNNotificationAction(identifier: "discard", title: "Stop and Delete…", options: [.foreground, .destructive])
                ], intentIdentifiers: [])
        ])
        controller.notify = { [weak self] title, body, recording in
            guard let self, self.controller.settings.notifications else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let recording {
                content.categoryIdentifier = "recording"
                content.userInfo = ["id": recording]
            }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated { self?.controller.willSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { @Sendable [weak self] _ in
            MainActor.assumeIsolated { self?.controller.didWake() }
        }

        timer = Timer(timeInterval: 1, repeats: true) { @Sendable [weak self] _ in MainActor.assumeIsolated { self?.controller.tick() } }
        RunLoop.main.add(timer!, forMode: .common)  // keeps running while the menu is open
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { @Sendable in quitApp() }
            source.resume()
            signals.append(source)
        }
        // Ask on first start rather than in the middle of the first call. Tests ask only when they need it.
        if ProcessInfo.processInfo.environment["AFORESAID_HOME"] == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        {
            center.requestAuthorization(options: [.alert]) { @Sendable _, _ in DispatchQueue.main.async { self.controller.check { _ in } } }
        }
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let controller, controller.hasToFinish else {
            controller?.finishBeforeQuitting {}
            server?.stop()
            return .terminateNow
        }
        controller.finishBeforeQuitting { self.leave() }
        // A stuck audio device must not keep the Mac from shutting down. The recording is then found at the next start.
        Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { @Sendable _ in
            MainActor.assumeIsolated { self.leave() }
        }.fireInModalModes()
        return .terminateLater
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        server.stop()
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async
        -> UNNotificationPresentationOptions
    { [.banner] }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["id"] as? String, action = response.actionIdentifier
        await MainActor.run {
            // An old notification must not touch a newer recording.
            guard let id, id == controller.status.recording?.id else { return }
            if action == "stop" { controller.stop(id) } else if action == "discard" { menu.discard(id) }
        }
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
