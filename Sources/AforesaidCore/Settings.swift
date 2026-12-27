import Foundation

public struct Settings: Codable, Equatable, Sendable {
    /// The switch for recording calls without being asked, for all apps.
    public var automatic = true
    /// Nothing starts by itself before this time. The switch above keeps its value.
    public var suspendedUntil: Date?
    /// The user's choice per app, by ID. An app without an entry uses its default.
    public var appAutomatic: [String: Bool] = [:]
    /// Call apps the user added.
    public var customApps: [CallApp] = []
    /// Make a transcript after every recording.
    public var transcribe = true
    /// Show the text while a call is being recorded.
    public var live = true
    public var notifications = true
    /// Days until the sound of a transcribed recording is deleted. 0 keeps it for good.
    public var keepAudioDays = 30
    public static let keepAudioRange = 0...3650

    public init() {}

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A settings file without this answer has lost it. Recording must not come back on by itself.
        automatic = try c.decodeIfPresent(Bool.self, forKey: .automatic) ?? false
        suspendedUntil = try c.decodeIfPresent(Date.self, forKey: .suspendedUntil)
        appAutomatic = try c.decodeIfPresent([String: Bool].self, forKey: .appAutomatic) ?? appAutomatic
        customApps = try c.decodeIfPresent([CallApp].self, forKey: .customApps) ?? customApps
        transcribe = try c.decodeIfPresent(Bool.self, forKey: .transcribe) ?? transcribe
        live = try c.decodeIfPresent(Bool.self, forKey: .live) ?? live
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? notifications
        keepAudioDays = try c.decodeIfPresent(Int.self, forKey: .keepAudioDays) ?? keepAudioDays
    }

    /// Built-in apps come first and cannot be replaced.
    public var apps: [CallApp] {
        var all = CallApp.builtIn
        for app in customApps where !all.contains(where: { $0.id == app.id }) { all.append(app) }
        return all
    }

    public func isAutomatic(_ app: CallApp) -> Bool { appAutomatic[app.id] ?? app.automaticByDefault }

    public func isActive(at now: Date) -> Bool { automatic && (suspendedUntil.map { $0 <= now } ?? true) }

    /// The apps whose calls may start a recording by themselves right now.
    public func automaticApps(at now: Date) -> Set<String> {
        isActive(at: now) ? Set(apps.filter(isAutomatic).map(\.id)) : []
    }

    public mutating func apply(_ request: AutomaticRequest) {
        if !request.on, let until = request.until {
            suspendedUntil = until
            return
        }
        automatic = request.on
        suspendedUntil = nil
    }

    public mutating func apply(_ request: AppRequest) throws {
        if let name = request.name {
            guard !apps.contains(where: { $0.id == request.id || $0.programs.contains(request.id) }) else {
                throw StorageError("\(name) is already in the list.")
            }
            guard request.id.contains("."), !request.id.contains("/"), !request.id.contains(" ") else {
                throw StorageError("\(request.id) is not a bundle ID.")
            }
            customApps.append(CallApp(id: request.id, name: name, programs: [request.id]))
        }
        guard apps.contains(where: { $0.id == request.id }) else { throw StorageError("There is no call app \(request.id).") }
        appAutomatic[request.id] = request.automatic
    }

    public mutating func apply(_ request: PreferencesRequest) throws {
        if let days = request.keepAudioDays {
            guard request.keepAudioDaysBefore == nil || request.keepAudioDaysBefore == keepAudioDays else {
                throw StorageError("This was changed elsewhere in the meantime. Nothing was changed now.")
            }
            guard Self.keepAudioRange.contains(days) else { throw StorageError("Sound can be kept for 1 to 3650 days, or 0 for good.") }
            keepAudioDays = days
        }
        transcribe = request.transcribe ?? transcribe
        live = request.live ?? live
        notifications = request.notifications ?? notifications
    }

    public mutating func removeApp(_ id: String) throws {
        guard customApps.contains(where: { $0.id == id }) else { throw StorageError("\(id) is not an app you added.") }
        customApps.removeAll { $0.id == id }
        appAutomatic[id] = nil
    }

    public static func startOfTomorrow(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now)!)
    }
}
