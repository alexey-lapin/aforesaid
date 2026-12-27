import AforesaidCore
import Foundation
import Network

/// An answer that stays open and sends news as they come (server-sent events). The page reads it with `fetch`, because the
/// browser's own `EventSource` cannot send the key.
@MainActor
final class EventStream {
    private let connection: NWConnection
    private var waiting = 0
    private var moved = now()
    /// Someone who reads this slowly is dropped. The page comes back by itself and gets everything again.
    private static let limit = 8_000_000

    init(_ connection: NWConnection) {
        self.connection = connection
        push(Answer.head(200, "text/event-stream", nil))
    }

    func send(_ name: String, _ value: some Encodable) {
        guard let line = attempt(Log.server, "Encoding live text", { try JSON.line(value) }) else { return }
        push(Data("event: \(name)\ndata: ".utf8) + line + Data("\n".utf8))
    }
    /// A comment, which readers skip.
    func beat() {
        // Someone who takes nothing for a minute gives up the place.
        if waiting > 0, now() - moved > 60 { return connection.cancel() }
        push(Data(":\n\n".utf8))
    }

    func end() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [connection] in connection.cancel() }
        connection.send(
            content: Data("event: end\ndata: {}\n\n".utf8), isComplete: true,
            completion: .contentProcessed { @Sendable [connection] _ in connection.cancel() })
    }

    private func push(_ data: Data) {
        guard waiting + data.count <= Self.limit else { return connection.cancel() }
        if waiting == 0 { moved = now() }
        waiting += data.count
        connection.send(
            content: data,
            completion: .contentProcessed { @Sendable [weak self, connection] error in
                if error != nil { connection.cancel() }
                MainActor.assumeIsolated {
                    self?.waiting -= data.count
                    self?.moved = now()
                }
            })
    }
}
