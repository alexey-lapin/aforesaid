import Synchronization

/// What the user wants from the running recording. It counts from the moment of the click, from any thread, however busy the
/// devices and the disk are.
final class Wishes: Sendable {
    private struct State {
        var end = Double.infinity
        var stopping = false
        var pauseWanted = false
        /// Counts pause and resume requests, so that a late resume cannot undo a newer pause.
        var request = 0
    }
    private let state = Mutex(State())

    /// No sound after this moment may be kept. It only ever moves earlier, until recording really begins again.
    var end: Double { state.withLock { $0.end } }
    var stopping: Bool { state.withLock { $0.stopping } }
    var pauseWanted: Bool { state.withLock { $0.pauseWanted } }

    func pause(at time: Double) {
        state.withLock {
            $0.request += 1
            $0.pauseWanted = true
            $0.end = min($0.end, time)
        }
    }

    /// Returns the number of this request, for `mayResume`.
    func resume() -> Int {
        state.withLock {
            $0.request += 1
            $0.pauseWanted = false
            return $0.request
        }
    }

    func stop(at time: Double) {
        state.withLock {
            $0.stopping = true
            $0.end = min($0.end, time)
        }
    }

    /// Whether recording may begin again now. If so, new sound is kept from here on.
    func mayResume(_ request: Int) -> Bool {
        state.withLock {
            guard !$0.stopping, $0.request == request else { return false }
            $0.end = .infinity
            return true
        }
    }
}
