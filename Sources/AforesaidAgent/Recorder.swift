import AVFoundation
import AforesaidCore
import CoreAudio
import Synchronization

/// Records the microphone and the programs of one call for one recording. It does not know which call apps exist.
/// An actor on a queue of its own, because opening devices can block and a slow stop must never delay the next recording.
actor Recorder: RecordingRun {
    /// What to record besides the microphone.
    struct Source: Sendable {
        var name: String
        var programs: [String]
        /// A call is known to be running, so missing sound is a problem rather than normal.
        var expected: Bool
        /// The call is only known by its use of the microphone and speakers, so its end can be missed.
        var uncertain: Bool
    }

    struct Snapshot: Sendable {
        var started = false
        var paused = false
        var micReceiving = false
        var remoteReceiving = false
        var micPeak: Float = 0
        var remotePeak: Float = 0
        var micDevice: String?
        var heardMic = false
        var heardRemote = false
        var warnings: [String] = []
        /// Seconds since the other side last made a sound.
        var remoteQuiet = 0.0
        /// Why the recording could not be written completely.
        var failure: String?
        /// Some sound was dropped.
        var lost = false
        /// Seconds for which the app used only the microphone or only the speakers.
        var oneSided = 0
        /// When this was last renewed. An old time means the recorder is stuck.
        var updated = now()
    }

    private let source: Source
    private nonisolated let queue = DispatchSerialQueue(label: "aforesaid.recorder", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let log: LineLog
    private let origin: Double
    private let mic: Track
    private let remote: Track
    private var tap: AppTap?
    private var watcher: AudioWatcher?
    private var micWatcher: AudioWatcher?
    private var timer: DispatchSourceTimer?
    private var refreshPlanned = false

    private var micDevice: AudioObjectID?
    private var micName: String?
    private var micFormat: AudioStreamBasicDescription?
    private var micTriedAt = -Double.infinity
    private var tapped: Set<String> = []
    private var tapTriedAt = -Double.infinity
    private var output = ""
    private var paused = false
    private var ticks = 0
    private var silentWhilePlaying = 0
    private var noRemote = 0
    private var oneSided = 0
    private var micZeros = 0
    private var lastRemoteSound: Double
    private var warned: Set<String> = []

    /// Shared with the controller, which must never wait for a device.
    private struct Control {
        var snapshot = Snapshot()
        var stopping = false
        /// Counts pause and resume requests, so that a late resume cannot undo a newer pause.
        var request = 0
        var pauseWanted = false
    }
    private let control = Mutex(Control())
    private let cutoff = Cutoff()
    nonisolated var pauseWanted: Bool { control.withLock { $0.pauseWanted } }
    nonisolated var snapshot: Snapshot { control.withLock { $0.snapshot } }
    private var stopped: Bool { control.withLock { $0.stopping } }

    init(folder: URL, source: Source) throws {
        self.source = source
        origin = now()
        lastRemoteSound = origin
        log = try LineLog(folder.appendingPathComponent("timing.jsonl"))
        mic = Track(name: "mic", folder: folder, log: log, origin: origin, cutoff: cutoff)
        remote = Track(name: "remote", folder: folder, log: log, origin: origin, cutoff: cutoff)
        log.write("clock", ["at": 0, "wall": Date().timeIntervalSince1970])
        queue.async { self.assumeIsolated { $0.begin() } }
    }

    // MARK: Control

    private func begin() {
        guard !stopped else { return }
        watcher = AudioWatcher(
            system,
            [
                kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice,
                kAudioHardwarePropertyProcessObjectList
            ], queue: queue
        ) { [weak self] in self?.assumeIsolated { $0.planRefresh() } }
        output = deviceName(defaultDevice(input: false))
        openBoth()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { @Sendable [weak self] in self?.assumeIsolated { $0.tick() } }
        t.resume()
        timer = t
    }

    nonisolated func setPaused(_ pause: Bool, _ done: @escaping @MainActor @Sendable () -> Void) {
        let end = now() - origin
        let mine = control.withLock {
            $0.request += 1
            $0.pauseWanted = pause
            if pause { cutoff.set(end) }
            return $0.request
        }
        queue.async {
            self.assumeIsolated { $0.carryOut(pause, mine, end) }
            DispatchQueue.main.async { done() }
        }
    }

    private func carryOut(_ pause: Bool, _ mine: Int, _ end: Double) {
        let resuming = !pause && paused
        let allowed = control.withLock {
            guard !$0.stopping, pause || $0.request == mine else { return false }
            if resuming { cutoff.set(.infinity) }
            return true
        }
        guard paused != pause, allowed else { return }
        paused = pause
        if pause {
            closeBoth(at: end)
            log.write("paused", ["at": end])
        } else {
            event("resumed")
            openBoth()
        }
        publish()
    }

    /// Both tracks end at the moment of this call, even if closing them takes longer.
    nonisolated func stop(_ done: @escaping @MainActor @Sendable (Snapshot) -> Void) {
        let end = now() - origin
        control.withLock {
            $0.stopping = true  // also ends the wait for a slow microphone
            cutoff.set(end)
        }
        queue.async {
            self.assumeIsolated { $0.finish(at: end) }
            let last = self.snapshot
            DispatchQueue.main.async { done(last) }
        }
    }

    private func finish(at end: Double) {
        timer?.cancel()
        watcher = nil
        closeBoth(at: end)
        log.write("clock", ["at": now() - origin, "wall": Date().timeIntervalSince1970])
        log.write("end", ["at": end])
        publish()
    }

    private func openBoth() {
        // The microphone opens first: it can switch a Bluetooth headset to call mode, which would break an existing tap.
        let before = mic.readLevel().buffers, deadline = now() + 3
        openMic()
        while mic.isOpen, mic.readLevel().buffers == before, now() < deadline, !stopped { usleep(10_000) }
        if !stopped { openTap("start") }
    }

    /// Both tracks stop at the same moment, even if closing one of them takes a while.
    private func closeBoth(at end: Double) {
        cutoff.set(end)
        remote.close()
        tap?.destroy()
        tap = nil
        tapped = []
        mic.close()
        micWatcher = nil
        micDevice = nil
        micName = nil
        micFormat = nil
    }

    // MARK: Devices

    private func inputFormat(_ device: AudioObjectID) -> AudioStreamBasicDescription? {
        read(device, kAudioDevicePropertyStreamFormat, AudioStreamBasicDescription(), scope: kAudioObjectPropertyScopeInput)
    }

    private func openMic() {
        mic.close()
        micTriedAt = now()
        micDevice = defaultDevice(input: true)
        micName = micDevice.map { deviceName($0) }
        micFormat = micDevice.flatMap(inputFormat)
        guard let device = micDevice, let micFormat, let micName else { return warn("no-mic", "There is no microphone to record.") }
        do {
            try mic.open(device, format: micFormat, label: micName)
            micWatcher = AudioWatcher(device, [kAudioDevicePropertyNominalSampleRate], queue: queue) { [weak self] in
                self?.assumeIsolated { $0.planRefresh() }
            }
            settled("no-mic")
            settled("mic-error")
        } catch {
            micDevice = nil  // so that the next check tries again
            warn("mic-error", "The microphone could not be opened: \(error)")
        }
    }

    private func openTap(_ why: String) {
        tapTriedAt = now()
        guard let mine = AudioProcess.all()?.filter({ $0.belongs(to: source.programs) }), !mine.isEmpty else { return }
        do {
            // The old tap keeps recording until the new one exists.
            let new = try AppTap(processes: mine)
            remote.close()
            tap?.destroy()
            tap = new
            tapped = Set(mine.map(key))
            if why != "no data" { silentWhilePlaying = 0 }
            try remote.open(new.device, format: new.format, label: Set(mine.map(\.bundleID)).sorted().joined(separator: ", "))
            event("tap", ["why": why])
            settled("tap-error")
        } catch {
            if !remote.isOpen {
                tap?.destroy()
                tap = nil
                tapped = []
            }
            warn("tap-error", "The sound of \(source.name) could not be recorded: \(error)")
        }
    }

    private func key(_ p: AudioProcess) -> String { "\(p.object) \(p.pid) \(p.bundleID)" }

    /// Devices often change several times in a row, for example when AirPods connect. React once things settle.
    private func planRefresh() {
        guard !refreshPlanned else { return }
        refreshPlanned = true
        queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.assumeIsolated {
                $0.refreshPlanned = false
                $0.refresh()
            }
        }
    }

    private func refresh() {
        guard !stopped, !paused else { return }
        let time = now()
        let device = defaultDevice(input: true), format = device.flatMap(inputFormat)
        if device != micDevice || format?.mSampleRate != micFormat?.mSampleRate
            || format?.mChannelsPerFrame != micFormat?.mChannelsPerFrame || !mic.isOpen
        {
            // After a failure, try again every second rather than on every event.
            if device != micDevice && micDevice != nil || time - micTriedAt >= 1 { openMic() }
        }
        let newOutput = deviceName(defaultDevice(input: false))
        if newOutput != output {
            output = newOutput
            event("output", ["device": newOutput])
        }

        guard let mine = AudioProcess.all()?.filter({ $0.belongs(to: source.programs) }), !mine.isEmpty else { return }
        if !Set(mine.map(key)).isSubset(of: tapped) {
            // At once if a working tap misses a new process. After a failure, wait before trying again.
            let wait = tap == nil ? 1.0 : warned.contains("tap-error") ? 10 : 0
            if time - tapTriedAt >= wait { openTap(tap == nil ? "app appeared" : "new process") }
        } else if let tap, tap.formatChanged {
            openTap("format changed")
        }
    }

    // MARK: Watching

    private func tick() {
        guard !stopped else { return }
        ticks += 1
        refresh()
        if ticks % 60 == 0 { log.write("clock", ["at": now() - origin, "wall": Date().timeIntervalSince1970]) }
        if !paused { watch() }
        publish()
    }

    private func watch() {
        let at = now() - origin, m = mic.readLevel(), r = remote.readLevel()
        // No data at all is a broken device, unlike silence, so reopening is safe. Not more than every ten seconds.
        if mic.isOpen, at - max(m.last, micTriedAt - origin) > 10 {
            event("mic_stalled")
            warn("mic-stalled", "The microphone \(micName ?? "") stopped sending sound. Opening it again.")
            openMic()
        } else if m.buffers > 0, at - m.last < 2 {
            settled("mic-stalled")
        }
        if tap != nil, at - max(r.last, tapTriedAt - origin) > 10 {
            event("tap_stalled")
            openTap("no data")
        }

        let mine = AudioProcess.all()?.filter { $0.belongs(to: source.programs) } ?? []
        // Counted here rather than from the last attempt, so that trying again and again does not hide the problem.
        let playing = mine.contains { $0.playsOutput == true }
        noRemote = source.expected && mine.isEmpty || playing && at - r.last > 2 ? noRemote + 1 : 0
        if noRemote == 20 {
            warn("no-remote", "No sound data comes from \(source.name), so only your microphone is recorded.")
        } else if noRemote == 0 {
            settled("no-remote")
        }

        oneSided = source.uncertain && !(playing && mine.contains { $0.usesInput == true }) ? oneSided + 1 : 0
        if oneSided == 300 {
            warn(
                "one-sided",
                "\(source.name) has not used both microphone and speakers for five minutes. It stops by itself after half an hour. Stop it now if the call is over."
            )
        } else if oneSided == 0 {
            settled("one-sided")
        }

        if r.peak > 0 {
            lastRemoteSound = now()
            settled("remote-silent")
        }
        silentWhilePlaying = playing && r.peak == 0 ? silentWhilePlaying + 1 : 0
        // Five minutes of nobody speaking is possible. One minute without ever hearing anything is suspicious.
        if silentWhilePlaying == (r.heardSinceOpen ? 300 : 60) {
            warn("remote-silent", "\(source.name) is playing sound, but nothing is heard. Run `aforesaid doctor` to check the permission.")
        }
        if ticks == 60, !m.heard { warn("mic-silent", "Nothing was heard from the microphone \(micName ?? "") yet.") }
        if m.heard { settled("mic-silent") }
        // A working microphone always sends a little noise. Nothing but zeros means it is muted or broken.
        micZeros = m.buffers > 0 && m.peak == 0 ? micZeros + 1 : 0
        if micZeros == 30 { warn("mic-zeros", "The microphone \(micName ?? "") has sent complete silence for half a minute. Is it muted?") }
        if micZeros == 0 { settled("mic-zeros") }

        // Private and combined devices are how some apps clean up the microphone, and say nothing about the choice.
        let used = Set(mine.flatMap(\.inputDevices)).filter {
            let kind = read($0, kAudioDevicePropertyTransportType, UInt32(0))
            return kind != kAudioDeviceTransportTypeAggregate && kind != kAudioDeviceTransportTypeAutoAggregate
                && kind != kAudioDeviceTransportTypeVirtual && kind != nil
        }
        if let micDevice, used.count == 1, let theirs = used.first, theirs != micDevice, inputFormat(theirs) != nil {
            warn(
                "other-mic-\(theirs)",
                "\(source.name) uses \(deviceName(theirs)), but the recording uses \(micName ?? "another microphone").")
        }
    }

    /// Everything slow is read before taking the lock, because the menu waits for it.
    private func publish() {
        if mic.lostBuffers + remote.lostBuffers > 0 { warn("lost", "Some sound was lost because this Mac could not keep up.") }
        let m = mic.readLevel(reset: true), r = remote.readLevel(reset: true), time = now() - origin
        let failure = mic.failure ?? remote.failure ?? log.failure
        let quiet = now() - lastRemoteSound, lost = mic.lostBuffers + remote.lostBuffers > 0
        var new = snapshot  // only this queue changes it
        new.started = new.started || m.buffers + r.buffers > 0
        new.paused = paused
        new.micReceiving = mic.isOpen && m.buffers > 0 && time - m.last < 2
        new.remoteReceiving = tap != nil && r.buffers > 0 && time - r.last < 2
        new.micPeak = m.peak
        new.remotePeak = r.peak
        new.micDevice = micName
        new.heardMic = m.heard
        new.heardRemote = r.heard
        new.remoteQuiet = quiet
        new.failure = failure
        new.oneSided = paused ? 0 : oneSided
        new.updated = now()
        new.lost = lost
        control.withLock { [new] in $0.snapshot = new }
    }

    private func event(_ type: String, _ fields: [String: Any] = [:]) {
        log.write(type, fields.merging(["at": now() - origin]) { a, _ in a })
    }

    private func warn(_ key: String, _ text: String) {
        guard warned.insert(key).inserted else { return }
        event("warning", ["text": text])
        Log.sound.notice("Warning: \(key, privacy: .public)")
        control.withLock { if !$0.snapshot.warnings.contains(text) { $0.snapshot.warnings.append(text) } }
    }

    /// The problem is over. If it comes back, it is logged again.
    private func settled(_ key: String) { warned.remove(key) }
}
