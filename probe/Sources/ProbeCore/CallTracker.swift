/// Decides when a call starts, ends, or is replaced by another one, from the call markers seen at each check.
public struct CallTracker {
    public enum Event: Equatable { case started, ended, replaced }

    public let grace: Double
    public private(set) var inCall = false
    private var seen: Set<String> = []
    private var lastActive = 0.0

    public init(grace: Double = 15) { self.grace = grace }

    /// `ids` is nil when the check itself failed. Unknown never ends a call.
    public mutating func update(ids: Set<String>?, at now: Double) -> Event? {
        guard let ids else {
            if inCall { lastActive = now }
            return nil
        }
        if !inCall {
            guard !ids.isEmpty else { return nil }
            inCall = true
            seen = ids
            lastActive = now
            return .started
        }
        if ids.isEmpty {
            guard now - lastActive >= grace else { return nil }
            inCall = false
            seen = []
            return .ended
        }
        lastActive = now
        if ids.isDisjoint(with: seen) {
            seen = ids
            return .replaced
        }
        seen.formUnion(ids)
        return nil
    }
}
