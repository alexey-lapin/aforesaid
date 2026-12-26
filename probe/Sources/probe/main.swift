import AVFoundation
import Foundation
import ProbeCore

setvbuf(stdout, nil, _IOLBF, 0)
func say(_ text: String) { print(text) }

let root = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Aforesaid Probe", isDirectory: true)

func option(_ name: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: "--" + name), i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}

let command = CommandLine.arguments.dropFirst().first ?? "help"
let app = option("app") ?? "com.microsoft.teams2"
let phrase = option("marker") ?? "call in progress"

func finish(_ ok: Bool) -> Never { say(ok ? "DONE pass" : "DONE fail"); exit(ok ? 0 : 1) }

/// Without this, macOS would give the terminal's permissions to the probe and the result would mean nothing.
func requireOwnIdentity() {
    guard Bundle.main.bundleIdentifier != nil,
          ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"]?.hasPrefix("application.") == true else {
        say("Start this with ./probe.sh, not directly. macOS would test the terminal's permissions instead.")
        finish(false)
    }
}

func askForMicrophone(_ then: @escaping () -> Void) {
    AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async {
            say(granted ? "Microphone permission: allowed" : "Microphone permission: refused")
            then()
        }
    }
}

/// Plays a tone from another process, muted on the speakers, and checks that the tap really hears it.
func toneTest() -> Bool {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-tone-\(getpid()).caf")
    defer { try? FileManager.default.removeItem(at: url) }
    do {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 12)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.05 * sin(Float(i % 48000) * 2 * .pi * 440 / 48000) }
        do { let file = try AVAudioFile(forWriting: url, settings: format.settings); try file.write(from: buffer) }

        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [url.path]
        try player.run()
        defer { player.terminate(); player.waitUntilExit() }

        var source: AudioProcess?
        for _ in 0..<40 where source == nil {
            usleep(50_000)
            source = AudioProcess.all()?.first { $0.pid == player.processIdentifier }
        }
        guard let source else { say("System sound: the test player never appeared."); return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-tone-\(getpid())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let track = Track(name: "tone", folder: folder, log: try EventLog(folder.appendingPathComponent("events.jsonl")))
        let tap = try AppTap(processes: [source], muted: true)
        defer { track.close(); tap.destroy() }
        try track.open(tap.device, format: tap.format)
        // The first use shows the permission question, so allow time to answer it.
        for _ in 0..<90 {
            usleep(100_000)
            if track.snapshot().peak > 0.01 { break }
        }
        let result = Verdict.track(track.snapshot(), name: "System sound", whenSilent:
            "Allow Aforesaid Probe in Privacy & Security > Screen & System Audio Recording, then run this again.")
        say(result.text)
        return result.ok
    } catch { say("System sound: \(error)"); return false }
}

var session: Session?
var tracker = CallTracker(grace: Double(option("grace") ?? "") ?? 15)
var allPassed = true
var finished = 0
let wanted = Int(option("calls") ?? "")

func begin(_ reason: String) {
    do {
        session = try Session(app: app, root: root, reason: reason)
        say("Recording started.")
    } catch { say("Could not start: \(error)"); allPassed = false }
}

func end(_ reason: String) {
    guard let current = session else { return }
    session = nil
    if !current.stop(reason) { allPassed = false }
    finished += 1
    if let wanted, finished >= wanted { finish(allPassed) }
}

func every(_ seconds: Double, _ work: @escaping () -> Void) -> DispatchSourceTimer {
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now(), repeating: seconds)
    timer.setEventHandler(handler: work)
    timer.resume()
    return timer
}

var timers: [DispatchSourceTimer] = []
var signals: [DispatchSourceSignal] = []
for number in [SIGINT, SIGTERM] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { end("you stopped it"); finish(allPassed) }
    source.resume()
    signals.append(source)
}

switch command {
case "check":
    requireOwnIdentity()
    askForMicrophone { finish(toneTest()) }
case "watch":
    requireOwnIdentity()
    askForMicrophone {
        say("Waiting for a call in \(app). Join one now.")
        timers.append(every(1) {
            let event = tracker.update(ids: CallMarkers.ids(app: app, phrase: phrase), at: ProcessInfo.processInfo.systemUptime)
            switch event {
            case .started: begin("call marker")
            case .replaced: end("another call began"); begin("next call")
            case .ended: end("the call ended")
            case nil: break
            }
            session?.tick()
        })
    }
case "record":
    requireOwnIdentity()
    askForMicrophone {
        begin("started by hand")
        timers.append(every(1) { session?.tick() })
        if let seconds = Double(option("seconds") ?? "") {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { end("time is up"); finish(allPassed) }
        }
    }
default:
    say("Commands: check, watch, record. Start them with ./probe.sh.")
    exit(command == "help" ? 0 : 2)
}
dispatchMain()
