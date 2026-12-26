import AVFoundation
import CoreAudio
import Foundation
import ProbeCore

/// One JSON object per line: what happened and when.
final class EventLog {
    private let handle: FileHandle
    private let lock = NSLock()
    init(_ url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        handle = try FileHandle(forWritingTo: url)
    }
    func write(_ type: String, _ fields: [String: Any] = [:]) {
        var line = fields
        line["type"] = type
        line["at"] = Date().ISO8601Format(.iso8601(timeZone: .current, includingFractionalSeconds: true))
        line["host"] = Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) / 1e9
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        lock.withLock { try? handle.write(contentsOf: data) }
    }
}

/// Records the microphone and one app until stopped, then writes a report. Used from the main queue only.
final class Session {
    let folder: URL
    private let app: String
    private let log: EventLog
    private let mic: Track
    private let remote: Track
    private var tap: AppTap?
    private var micDevice: AudioObjectID?
    private var micFormat: AudioStreamBasicDescription?
    private var tapped: Set<String> = []
    private var output: String
    private var notes: [String] = []
    private var ticks = 0
    private var zeroWhilePlaying = 0
    private var warnedZero = false
    private let started = Date()

    init(app: String, root: URL, reason: String) throws {
        self.app = app
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd_HHmmss"
        var url = root.appendingPathComponent(stamp.string(from: started))
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = root.appendingPathComponent(stamp.string(from: started) + "-\(n)")
            n += 1
        }
        folder = url
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        log = try EventLog(folder.appendingPathComponent("events.jsonl"))
        mic = Track(name: "mic", folder: folder, log: log)
        remote = Track(name: "remote", folder: folder, log: log)
        output = deviceName(defaultDevice(input: false))
        log.write("start", ["app": app, "reason": reason, "output": output,
                            "macos": ProcessInfo.processInfo.operatingSystemVersionString])
        // The microphone opens first: it can switch a Bluetooth headset to call mode, which would break an existing tap.
        openMic()
        let deadline = Date().addingTimeInterval(3)
        while mic.snapshot().buffers == 0, Date() < deadline { usleep(50_000) }
        openTap(why: "start")
    }

    private func note(_ text: String) {
        notes.append(Date().formatted(date: .omitted, time: .standard) + "  " + text)
        log.write("note", ["text": text])
        say(text)
    }

    private func inputFormat(_ device: AudioObjectID) -> AudioStreamBasicDescription? {
        read(device, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(), scope: kAudioObjectPropertyScopeInput)
    }

    private func openMic() {
        micDevice = defaultDevice(input: true)
        micFormat = micDevice.flatMap(inputFormat)
        guard let micDevice, let micFormat else { return note("There is no microphone to record.") }
        do {
            try mic.open(micDevice, format: micFormat)
            note("Microphone: \(deviceName(micDevice)), \(Int(micFormat.mSampleRate)) Hz, \(micFormat.mChannelsPerFrame) channel(s)")
        } catch { note("Microphone: \(error)") }
    }

    private func openTap(why: String) {
        guard let all = AudioProcess.all() else { return note("Could not list the programs that use audio.") }
        let mine = all.filter { $0.belongs(to: app) }
        guard !mine.isEmpty else { return }
        remote.close()
        tap?.destroy()
        tap = nil
        tapped = Set(mine.map { "\($0.pid) \($0.bundleID)" })
        do {
            let new = try AppTap(processes: mine)
            tap = new
            try remote.open(new.device, format: new.format)
            note("App sound (\(why)): recording \(Set(mine.map(\.bundleID)).sorted().joined(separator: ", "))")
        } catch { note("App sound: \(error)") }
    }

    /// Called once a second.
    func tick() {
        ticks += 1
        let device = defaultDevice(input: true)
        let format = device.flatMap(inputFormat)
        if device != micDevice || format?.mSampleRate != micFormat?.mSampleRate
            || format?.mChannelsPerFrame != micFormat?.mChannelsPerFrame {
            note("The microphone changed.")
            openMic()
        }
        let newOutput = deviceName(defaultDevice(input: false))
        if newOutput != output { note("The sound output changed from \(output) to \(newOutput)."); output = newOutput }

        let mine = AudioProcess.all()?.filter { $0.belongs(to: app) }
        if let mine, !mine.isEmpty, !Set(mine.map { "\($0.pid) \($0.bundleID)" }).isSubset(of: tapped) {
            openTap(why: tap == nil ? "app appeared" : "app has a new process")
        }
        let playing = mine?.contains { $0.playsOutput } ?? false
        let micPeak = mic.takeRecentPeak(), remotePeak = remote.takeRecentPeak()
        zeroWhilePlaying = playing && remotePeak == 0 ? zeroWhilePlaying + 1 : 0
        if zeroWhilePlaying == 20, !warnedZero {
            warnedZero = true
            note("Warning: the app has had its sound output open for 20 s, but its track is completely silent.")
        }
        log.write("level", ["mic": micPeak, "remote": remotePeak, "app_playing": playing,
                            "app_uses_mic": mine?.contains { $0.usesInput } ?? false])
        if ticks % 5 == 0 { say("  recording \(ticks) s   you \(decibels(micPeak))   app \(decibels(remotePeak))") }
    }

    @discardableResult
    func stop(_ reason: String) -> Bool {
        remote.close()
        tap?.destroy()
        mic.close()
        log.write("stop", ["reason": reason])
        let m = mic.snapshot(), r = remote.snapshot()
        let micResult = Verdict.track(m, name: "Your microphone", whenSilent: "Check Privacy & Security > Microphone.")
        let appResult = Verdict.track(r, name: "The other side", whenSilent: tapped.isEmpty
            ? "\(app) never used audio, so there was nothing to record. Is it running, and is the name right?"
            : "Run ./probe.sh check. If that passes, nobody spoke or the app plays sound in a way we do not catch.")
        let ok = micResult.ok && appResult.ok
        var lines = ["Aforesaid Probe \(started.formatted(date: .abbreviated, time: .standard))", "",
                     "RESULT: \(ok ? "PASS" : "FAIL")", "",
                     "[\(micResult.ok ? "ok" : "!!")] \(micResult.text)", "[\(appResult.ok ? "ok" : "!!")] \(appResult.text)"]
        if let warning = Verdict.copies(similarity(m.envelope, r.envelope)) { lines.append("[!!] \(warning)") }
        if let a = m.firstTime, let b = r.firstTime {
            lines.append(String(format: "The app track starts %.2f s after the microphone.", b - a))
        }
        for (name, s) in [("microphone", m), ("app", r)] {
            let total = s.gaps.reduce(0) { $0 + $1.seconds }
            lines.append(String(format: "Gaps in the %@ track: %d, %.2f s in total. Longest silence: %.0f s.",
                                name, s.gaps.count, total, s.longestZeroRun))
            for g in s.gaps { log.write("gap", ["track": name, "host": g.at, "seconds": g.seconds]) }
        }
        lines += ["", "What happened:"] + notes.map { "  " + $0 } + ["", "Stopped: \(reason)"]
        try? (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("report.txt"),
                                                          atomically: true, encoding: .utf8)
        say(lines.joined(separator: "\n"))
        say("Files: \(folder.path)")
        return ok
    }
}
