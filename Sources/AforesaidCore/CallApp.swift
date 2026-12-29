/// One kind of call Aforesaid can record. Everything specific to an app is here, as data.
public struct CallApp: Codable, Equatable, Identifiable, Sendable {
    /// How we notice a call.
    public enum Signal: Codable, Equatable, Sendable {
        /// The app holds a system power marker with this text during a call. Each call has its own marker.
        case marker(String)
        /// The app uses the microphone and plays sound at the same time. Two calls in quick succession look like one.
        case audio
    }

    public var id: String
    public var name: String
    /// Bundle IDs of the programs that carry the sound, which are not always the app itself. Helpers are included.
    public var programs: [String]
    public var signal: Signal
    /// Seconds without the signal before a call counts as over.
    public var grace: Double

    public init(id: String, name: String, programs: [String], signal: Signal = .audio, grace: Double = 15) {
        self.id = id
        self.name = name
        self.programs = programs
        self.signal = signal
        self.grace = grace
    }

    /// How many checks, one a second, must see the signal before it counts. A marker is certain; audio use can be a blip.
    public var sightings: Int { signal == .audio ? 3 : 1 }

    /// Apps with a surer sign of a call than their use of sound, by bundle ID in lower case. They are added like any other app.
    private static let signals: [String: Signal] = [
        "com.microsoft.teams2": .marker("call in progress")
    ]
    /// With the best way we know to notice its calls.
    var bestNoticed: CallApp {
        var app = self
        app.signal = Self.signals[id.lowercased()] ?? signal
        return app
    }

    /// What is part of macOS and cannot be added as an app.
    public static let builtIn = [
        // Both are only windows: macOS runs the sound of their calls, including calls passed on from an iPhone, in one
        // background program and does not say whose call it is.
        CallApp(id: "iphone", name: "iPhone or FaceTime", programs: ["com.apple.avconferenced"])
    ]
}
