import AVFoundation
import AforesaidCore

/// Plays a muted tone from another process and checks that it is really heard. macOS reports success and delivers pure
/// silence when the permission is missing, so this is the only reliable test. The first run shows the permission question.
func testSystemAudio() -> Check {
    let name = "System audio"
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-tone-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("tone.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 32)!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.05 * sin(Float(i % 48000) * 2 * .pi * 440 / 48000) }
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }

        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [url.path]
        try player.run()
        defer {
            player.terminate()
            player.waitUntilExit()
        }
        var source: AudioProcess?
        for _ in 0..<60 where source == nil {
            usleep(50_000)
            source = AudioProcess.all()?.first { $0.pid == player.processIdentifier }
        }
        guard let source else { return Check(name, false, "The test sound did not start. Try again.") }
        let track = Track(name: "tone", folder: folder, log: try LineLog(folder.appendingPathComponent("log")), origin: 0, wishes: Wishes())
        let tap = try AppTap(processes: [source], muted: true)
        defer {
            track.close()
            tap.destroy()
        }
        try track.open(tap.device, format: tap.format, label: "tone")
        for _ in 0..<280 {
            usleep(100_000)
            if track.readLevel().peak > 0.01 { return Check(name, true, "A test sound was heard.") }
            if !player.isRunning { break }
        }
        return Check(
            name, false,
            "The test sound was not heard. Allow Aforesaid in System Settings > Privacy & Security > "
                + "Screen & System Audio Recording, then run this again.")
    } catch { return Check(name, false, "\(error)") }
}
