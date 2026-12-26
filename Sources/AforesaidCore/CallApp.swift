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
    /// Whether calls are recorded without asking, unless the user chose otherwise.
    public var automaticByDefault: Bool

    public init(
        id: String, name: String, programs: [String], signal: Signal = .audio, grace: Double = 15,
        automaticByDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.programs = programs
        self.signal = signal
        self.grace = grace
        self.automaticByDefault = automaticByDefault
    }

    /// How many checks, one a second, must see the signal before it counts. A marker is certain; audio use can be a blip.
    public var sightings: Int { signal == .audio ? 3 : 1 }

    public static let builtIn = [
        CallApp(
            id: "teams", name: "Teams", programs: ["com.microsoft.teams2"], signal: .marker("call in progress"),
            automaticByDefault: true),
        // Both are only windows: macOS runs the sound of their calls, including calls passed on from an iPhone, in one
        // background program and does not say whose call it is. Off by default, because these are often private calls.
        CallApp(
            id: "iphone", name: "iPhone or FaceTime",
            programs: ["com.apple.avconferenced"])
    ]
}
