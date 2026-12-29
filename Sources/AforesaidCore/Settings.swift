import Foundation

public struct Settings: Codable, Equatable, Sendable {
    /// The switch for recording calls without being asked, for all apps.
    public var automatic = false
    /// Nothing starts by itself before this time. The switch above keeps its value.
    public var suspendedUntil: Date?
    /// The user's choice per app, by ID. Nothing is chosen for them.
    public var appAutomatic: [String: Bool] = [:]
    /// Call apps the user added.
    public var customApps: [CallApp] = []
    /// Make a transcript after every recording.
    public var transcribe = true
    /// Which model writes it.
    public var speech = SpeechChoice.automatic
    /// Where models are downloaded from instead of Hugging Face.
    public var modelHost: String?
    /// Show the text while a call is being recorded.
    public var live = true
    public var notifications = true
    /// The language into which new recordings are translated. Nil is none.
    public var translateTo: String?
    public var summary = SummarySettings()
    /// How long the sound of transcribed recordings is kept.
    public var keeping = Keeping(originals: 7, merged: 30)

    public init() {}

    /// Built-in apps come first and cannot be replaced.
    public var apps: [CallApp] {
        var all = CallApp.builtIn
        for app in customApps where !all.contains(where: { $0.id == app.id }) { all.append(app.bestNoticed) }
        return all
    }

    public func isAutomatic(_ app: CallApp) -> Bool { appAutomatic[app.id] ?? false }

    public var chosenApps: Set<String> { Set(apps.filter(isAutomatic).map(\.id)) }

    public func isActive(at now: Date) -> Bool { automatic && (suspendedUntil.map { $0 <= now } ?? true) }

    /// The apps whose calls may start a recording by themselves right now.
    public func automaticApps(at now: Date) -> Set<String> {
        isActive(at: now) ? chosenApps : []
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
            // macOS does not tell upper and lower case apart here, and neither does the recorder.
            let id = request.id.lowercased()
            guard !apps.contains(where: { app in ([app.id] + app.programs).contains { $0.lowercased() == id } }) else {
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
        if let new = request.keeping {
            guard request.keepingBefore == nil || request.keepingBefore == keeping else {
                throw StorageError("This was changed elsewhere in the meantime. Nothing was changed now.")
            }
            guard new.isValid else { throw StorageError("Sound can be kept for 1 to 3650 days, or 0 for good.") }
            keeping = new
        }
        if let change = request.summary { try summary.apply(change) }
        if let to = request.translateTo { translateTo = try Translating.checked(to) }
        if let host = request.modelHost { modelHost = try ModelSet.checkedHost(host) }
        transcribe = request.transcribe ?? transcribe
        speech = request.speech ?? speech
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
