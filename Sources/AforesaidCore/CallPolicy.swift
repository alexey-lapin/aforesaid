/// Decides when one app's call starts, ends, or is replaced by another one, from the signals seen at each check.
public struct CallTracker: Sendable {
    public enum Event: Equatable, Sendable { case started, ended, replaced }

    private let grace: Double
    private let sightings: Int
    /// A second marker this soon after the start belongs to the same call. A later one is the next call.
    private let settling = 10.0

    public private(set) var inCall = false
    /// The signal was there at the last check, rather than only remembered during the grace period.
    public private(set) var present = false
    public private(set) var lastSeen = 0.0
    private var known = true
    private var markers: Set<String> = []
    private var latest: Set<String> = []
    private var startedAt = 0.0
    private var lastCheck: Double?
    /// Seconds for which the signal is known to be missing. Failed checks add nothing and take nothing away.
    public private(set) var absent = 0.0
    private var seen = 0
    private var missed = 0

    public init(grace: Double = 15, sightings: Int = 1) {
        self.grace = grace
        self.sightings = sightings
    }

    /// `ids` is nil when the check itself failed. Unknown never starts or ends a call.
    public mutating func update(ids: Set<String>?, at now: Double) -> Event? {
        let wasKnown = known, elapsed = now - (lastCheck ?? now)
        lastCheck = now
        latest = ids ?? []
        present = !latest.isEmpty
        known = ids != nil
        if present { lastSeen = now }

        guard inCall else {
            // One missed check is fine. More of them, or a long time without checking, starts the count again.
            missed = present ? 0 : missed + 1
            if missed > 1 || elapsed > 5 { seen = 0 }
            guard present else { return nil }
            seen += 1
            guard seen >= sightings else { return nil }
            begin(latest, at: now)
            return .started
        }
        guard let ids else { return nil }
        if ids.isEmpty {
            // After a long time without checking, for example because the Mac slept, one empty look proves little.
            if wasKnown { absent += elapsed > 5 ? 1 : elapsed }
            guard absent >= grace else { return nil }
            inCall = false
            seen = 0
            return .ended
        }
        absent = 0
        if ids.isDisjoint(with: markers) {
            begin(ids, at: now)
            return .replaced
        }
        if now - startedAt <= settling { markers.formUnion(ids) }
        return nil
    }

    private mutating func begin(_ ids: Set<String>, at now: Double) {
        inCall = true
        markers = ids
        startedAt = now
        absent = 0
    }

    /// The call is over although its signal is still there. The next one must be noticed from the beginning.
    mutating func end() {
        inCall = false
        seen = 0
        absent = 0
    }

    /// The user says this is a call, so there is no need to wait until it is certain.
    mutating func accept(at now: Double) {
        if present, !inCall { begin(latest, at: now) }
    }
}

/// Turns what all call apps are doing, the automatic switch and the user's choices into "start" and "stop".
/// There is one recording at a time, because there is one microphone and one user.
public struct CallPolicy: Sendable {
    public enum Action: Equatable, Sendable { case start(app: String), stop(String) }

    /// How the current recording came about. A recording made by hand outside a call ends only by hand, and `apps` are
    /// those whose sound it takes.
    public enum Origin: Equatable, Sendable { case none, call(app: String), manual(apps: Set<String>) }

    private var order: [String] = []
    private var trackers: [String: CallTracker] = [:]
    /// The user stopped the recording of this app's current call, so it must not start again by itself.
    private var declined: Set<String> = []
    /// When another call is waiting, the current one counts as over after this many seconds instead of the full grace period.
    private let handover = 3.0

    public init(apps: [CallApp]) { setApps(apps) }

    /// Calls that are already running are kept.
    public mutating func setApps(_ apps: [CallApp]) {
        order = apps.map(\.id)
        trackers = Dictionary(
            uniqueKeysWithValues: apps.map {
                ($0.id, trackers[$0.id] ?? CallTracker(grace: $0.grace, sightings: $0.sightings))
            })
        declined.formIntersection(order)
    }

    public func inCall(_ app: String) -> Bool { trackers[app]?.inCall ?? false }

    /// Seconds since this app's call was last seen. Longer than the grace period means that checks keep failing.
    public func unseen(_ app: String, at now: Double) -> Double { trackers[app].map { $0.inCall ? now - $0.lastSeen : 0 } ?? 0 }

    /// `seen` has an entry for every app. `automatic` lists the apps that may start by themselves right now.
    public mutating func tick(seen: [String: Set<String>?], at now: Double, automatic: Set<String>, recording: Origin) -> [Action] {
        var actions: [Action] = [], free = recording == .none
        for app in order {
            guard let event = trackers[app]?.update(ids: seen[app] ?? nil, at: now) else { continue }
            declined.remove(app)
            if recording == .call(app: app), event != .started {
                actions.append(.stop(event == .ended ? "the call ended" : "another call began"))
                free = true
            }
        }
        // Only a signal seen right now starts a recording, never one remembered during the grace period.
        let next = order.first { automatic.contains($0) && !declined.contains($0) && trackers[$0]!.inCall && trackers[$0]!.present }
        if !free, let next, case .call(let app) = recording, next != app, let old = trackers[app], !old.present, old.absent >= handover {
            trackers[app]!.end()
            actions.append(.stop("another call began"))
            free = true
        }
        if free, let next { actions.append(.start(app: next)) }
        return actions
    }

    /// Ends a call whose signal never went away.
    public mutating func callIsOver(_ app: String) {
        trackers[app]?.end()
        declined.remove(app)
    }

    /// The user stopped the recording. If it was a call's, that call is left alone from now on.
    public mutating func userStopped(_ recording: Origin) {
        switch recording {
        case .call(let app): declined.insert(app)
        case .manual(let apps): declined.formUnion(apps.filter { inCall($0) })
        case .none: break
        }
    }

    /// The call a recording started by hand belongs to, if one of these apps has one. Apps that are switched off must not be
    /// among them unless the user named them.
    public mutating func claim(at now: Double, among apps: Set<String>) -> String? {
        guard let app = order.first(where: { apps.contains($0) && trackers[$0]!.present }) else { return nil }
        trackers[app]!.accept(at: now)
        return app
    }
}
