import AforesaidCore
import Foundation

/// Finds out whether recording works on this Mac, by trying it.
@MainActor
final class Checks {
    private let mac: Mac
    private let folder: URL
    /// Everyone waiting for the running check. They all get the same answer.
    private var waiting: [([Check]) -> Void] = []

    init(mac: Mac, folder: URL) {
        self.mac = mac
        self.folder = folder
    }

    /// `state` is asked at the end, because the user may take a while to answer macOS.
    func run(_ state: @escaping () -> (apps: [CallApp], inCall: (String) -> Bool), _ done: @escaping ([Check]) -> Void) {
        waiting.append(done)
        guard waiting.count == 1 else { return }
        mac.testSound { [self] granted, sound in
            let free = mac.freeSpace(folder) ?? 0
            let (apps, inCall) = state()
            let seen = mac.calls(apps) { inCall($0) }
            let unknown = apps.filter { (seen[$0.id] ?? nil) == nil }.map(\.name)
            let calls = apps.filter { (seen[$0.id] ?? nil)?.isEmpty == false }.map(\.name)
            let device = mac.microphone()
            let result = [
                Check(
                    "Microphone", granted && device != nil,
                    granted
                        ? device.map { "Allowed. Using \($0)." } ?? "Allowed, but this computer has no microphone."
                        : "Allow Aforesaid in System Settings > Privacy & Security > Microphone."),
                sound,
                Check("Disk space", free > 5_000_000_000, "\(free / 1_000_000_000) GB free."),
                Check(
                    "Call detection", unknown.isEmpty,
                    !unknown.isEmpty
                        ? "macOS did not answer for \(unknown.joined(separator: ", "))."
                        : calls.isEmpty ? "No call right now." : "In a call: \(calls.joined(separator: ", ")).")
            ]
            let all = waiting
            waiting = []
            all.forEach { $0(result) }
        }
    }
}
