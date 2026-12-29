import Foundation

/// Where the agent listens and the secret a client must send. Kept in a file only the user can read.
public struct AgentInfo: Codable, Sendable {
    public var port: UInt16
    public var token: String
    public var pid: Int32
    public init(port: UInt16, token: String, pid: Int32) {
        self.port = port
        self.token = token
        self.pid = pid
    }
}

public struct AgentStatus: Codable, Sendable {
    public enum State: String, Codable, Sendable { case waiting, off, starting, recording, paused }
    public struct App: Codable, Sendable {
        public var id: String
        public var name: String
        public var automatic: Bool
        public var inCall: Bool
        /// Added by the user, so it can be removed again.
        public var custom: Bool
        public init(id: String, name: String, automatic: Bool, inCall: Bool, custom: Bool) {
            self.id = id
            self.name = name
            self.automatic = automatic
            self.inCall = inCall
            self.custom = custom
        }
    }
    public struct Sound: Codable, Sendable {
        /// Loudest sound in the last second, in decibels. Nil means pure silence.
        public var level: Double?
        /// Sound data is arriving, even if it is silent.
        public var receiving: Bool
        public init(level: Double?, receiving: Bool) {
            self.level = level
            self.receiving = receiving
        }
    }
    /// Making transcripts.
    public struct Work: Codable, Sendable {
        /// Of the needed models. Only while they are downloading, `progress` is about them.
        public enum Models: String, Codable, Sendable { case missing, waiting, downloading, ready }
        public var models: Models
        /// The IDs of the model sets that are being checked or downloaded. `progress` is about them.
        public var downloading: [String]
        /// Those that come after what is being done now.
        public var toDownload: [String]
        /// Why the last download of a model set failed, by its ID.
        public var downloadProblems: [String: String]
        /// Only then there is a choice of who writes the text after a call.
        public var hasParakeet: Bool
        /// The recording being transcribed right now.
        public var recording: String?
        public var progress: Double?
        public var queued: [String]
        public var problem: String?
        public init(
            models: Models, downloading: [String], toDownload: [String], downloadProblems: [String: String], hasParakeet: Bool,
            recording: String?,
            progress: Double?, queued: [String],
            problem: String?
        ) {
            self.models = models
            self.downloading = downloading
            self.toDownload = toDownload
            self.downloadProblems = downloadProblems
            self.hasParakeet = hasParakeet
            self.recording = recording
            self.progress = progress
            self.queued = queued
            self.problem = problem
        }
    }
    public var state: State
    /// The user's switch for all apps. It stays as it is while automatic recording is suspended.
    public var automatic: Bool
    public var suspendedUntil: Date?
    public var apps: [App]
    public var recording: Recording?
    public var mic: Sound?
    public var remote: Sound?
    public var micDevice: String?
    public var work: Work
    public var problems: [String]
    /// Another number means that some recording was changed, added or deleted.
    public var changes: Int
    public var live: LiveState
    /// Whose live text is being made, also for a moment after the recording is over.
    public var liveRecording: String?
    public enum LiveState: String, Codable, Sendable {
        /// Switched off, or nothing is being recorded.
        case off
        /// The speech models are not installed.
        case missing
        case starting, running
        /// It failed several times and is left alone. The transcript after the call does not depend on it.
        case failed
    }

    public init(
        state: State, automatic: Bool, suspendedUntil: Date?, apps: [App], recording: Recording?, mic: Sound?, remote: Sound?,
        micDevice: String?, work: Work, problems: [String],
        changes: Int, live: LiveState, liveRecording: String?
    ) {
        self.state = state
        self.automatic = automatic
        self.suspendedUntil = suspendedUntil
        self.apps = apps
        self.recording = recording
        self.mic = mic
        self.remote = remote
        self.micDevice = micDevice
        self.work = work
        self.problems = problems
        self.changes = changes
        self.live = live
        self.liveRecording = liveRecording
    }

    public var calls: [App] { apps.filter(\.inCall) }
}

/// Names the recording a command is about, so that it can never act on the next one by accident.
public struct RecordingRequest: Codable, Sendable {
    public var id: String
    public init(id: String) { self.id = id }
}

/// `app` limits the recording to one app from the list, whether it is chosen or not.
public struct StartRequest: Codable, Sendable {
    public var app: String?
    /// Only the call that `app` is in. Without it, nothing is started, because nobody would notice the end.
    public var inCall: Bool?
    /// The apps that were chosen when the user was told what this records. If they are others by now, nothing is started.
    public var chosen: Set<String>?
    public init(app: String? = nil, inCall: Bool? = nil, chosen: Set<String>? = nil) {
        self.app = app
        self.inCall = inCall
        self.chosen = chosen
    }
}

public struct AutomaticRequest: Codable, Sendable {
    public var on: Bool
    /// With `on` false: only suspend until then, and leave the switch as it is.
    public var until: Date?
    public init(on: Bool, until: Date? = nil) {
        self.on = on
        self.until = until
    }
}

public struct AppRequest: Codable, Sendable {
    public var id: String
    public var automatic: Bool
    /// Only when adding an app of the user's own. The ID is then its bundle ID.
    public var name: String?
    public init(id: String, automatic: Bool, name: String? = nil) {
        self.id = id
        self.automatic = automatic
        self.name = name
    }
}

/// The settings that are not about call apps.
public struct Preferences: Codable, Equatable, Sendable {
    public var transcribe: Bool
    public var speech: SpeechChoice
    /// Nil is Hugging Face.
    public var modelHost: String?
    public var live: Bool
    public var notifications: Bool
    public var translateTo: String?
    public var summary: SummarySettings
    public var keeping: Keeping
    public var openAtLogin: Bool
    public init(_ settings: Settings, openAtLogin: Bool) {
        transcribe = settings.transcribe
        speech = settings.speech
        modelHost = settings.modelHost
        live = settings.live
        notifications = settings.notifications
        translateTo = settings.translateTo
        summary = settings.summary
        keeping = settings.keeping
        self.openAtLogin = openAtLogin
    }
}

/// Changes only what is named.
public struct PreferencesRequest: Codable, Equatable, Sendable {
    public var transcribe: Bool?
    public var speech: SpeechChoice?
    /// Empty for Hugging Face.
    public var modelHost: String?
    public var live: Bool?
    public var notifications: Bool?
    /// Empty for none.
    public var translateTo: String?
    public var summary: SummaryChange?
    public var keeping: Keeping?
    /// What the user saw when choosing. If it is no longer so, the change is refused.
    public var keepingBefore: Keeping?
    public var openAtLogin: Bool?
    public init(
        transcribe: Bool? = nil, speech: SpeechChoice? = nil, modelHost: String? = nil, live: Bool? = nil, notifications: Bool? = nil,
        translateTo: String? = nil,
        summary: SummaryChange? = nil,
        keeping: Keeping? = nil,
        openAtLogin: Bool? = nil
    ) {
        self.transcribe = transcribe
        self.speech = speech
        self.modelHost = modelHost
        self.live = live
        self.notifications = notifications
        self.translateTo = translateTo
        self.summary = summary
        self.keeping = keeping
        self.openAtLogin = openAtLogin
    }
}

public struct DownloadRequest: Codable, Sendable {
    /// An optional one. Nil is all that are always needed.
    public var model: String?
    public init(model: String?) { self.model = model }
}

/// What was asked for with a download or an import, even if it has ended or failed already.
public struct ModelsAnswer: Codable, Sendable {
    public var sets: [String]
    public var status: AgentStatus
    public init(sets: [String], status: AgentStatus) {
        self.sets = sets
        self.status = status
    }
}

public struct ImportRequest: Codable, Sendable {
    /// Where copies of the models are. Nil lets the user choose in a window of the app.
    public var folder: String?
    public init(folder: String?) { self.folder = folder }
}

public struct TranscribeRequest: Codable, Sendable {
    /// Only for this time. Nil is what the settings say.
    public var speech: SpeechChoice?
    public init(speech: SpeechChoice?) { self.speech = speech }
}

/// A folder to show in the Finder. Only these, never a path from outside.
public struct ShowRequest: Codable, Sendable {
    public enum Folder: String, Codable, Sendable { case models, recordings, recording }
    public var folder: Folder
    /// Which one, for `recording`.
    public var id: String?
}

/// An app on this Mac that could be added as a call app.
public struct Program: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct Check: Codable, Sendable {
    public var name: String
    public var ok: Bool
    public var detail: String
    public init(_ name: String, _ ok: Bool, _ detail: String) {
        self.name = name
        self.ok = ok
        self.detail = detail
    }
}

public struct APIError: Codable, Error, LocalizedError, Sendable {
    public var error: String
    public init(_ error: String) { self.error = error }
    public var errorDescription: String? { error }
}

/// The small part of HTTP the local API needs.
public struct HTTPRequest: Equatable, Sendable {
    public var method: String
    public var path: String
    public var headers: [String: String]
    public var body: Data

    public enum Parsed: Equatable, Sendable { case incomplete, invalid, request(HTTPRequest) }

    public static let limit = 64 * 1024
    /// Enough for the voices of a thousand people.
    public static let largeLimit = 16 * 1024 * 1024

    /// `mayBeLarge` is asked before a large body is waited for. The request has no body yet then.
    public static func parse(_ data: Data, mayBeLarge: (HTTPRequest) -> Bool = { _ in false }) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > limit ? .invalid : .incomplete }
        guard data.distance(from: data.startIndex, to: end.lowerBound) <= limit else { return .invalid }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), first[1].hasPrefix("/") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].lowercased()
            guard headers[name] == nil else { return .invalid }  // a repeated Host or length is never legitimate here
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"), (0...largeLimit).contains(length)
        else { return .invalid }
        let request = HTTPRequest(method: String(first[0]), path: String(first[1]), headers: headers, body: Data())
        guard length <= limit || mayBeLarge(request) else { return .invalid }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        var whole = request
        whole.body = Data(body.prefix(length))
        return .request(whole)
    }

    /// Any website can send requests to 127.0.0.1, or give that address a name of its own. Neither may get an answer.
    public func isLocal(port: UInt16) -> Bool {
        let hosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
        guard let host = headers["host"], hosts.contains(host.lowercased()) else { return false }
        guard let origin = headers["origin"] else { return true }
        return hosts.map { "http://" + $0 }.contains(origin.lowercased())
    }

    public func bears(_ secret: String) -> Bool {
        let given = Array((headers["authorization"] ?? "").utf8), wanted = Array("Bearer \(secret)".utf8)
        guard given.count == wanted.count else { return false }
        return zip(given, wanted).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// The part of a file that a player asks for, so that it can jump.
public enum ByteRange: Equatable, Sendable {
    case all
    case part(Range<Int>)
    case impossible

    /// Only one range. A header that is not understood means the whole file, as the standard says.
    public init(_ header: String?, size: Int) {
        guard let header, header.hasPrefix("bytes=") else {
            self = .all
            return
        }
        let ends = header.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard ends.count == 2, !header.contains(",") else {
            self = .all
            return
        }
        switch (Int(ends[0]), Int(ends[1])) {
        case (let from?, let to) where from >= 0 && (to != nil || ends[1].isEmpty):
            if let to, to < from {
                self = .all
                return
            }
            self = from < size ? .part(from..<min(to ?? size - 1, size - 1) + 1) : .impossible
        case (nil, let last?) where ends[0].isEmpty && last >= 0:
            self = last > 0 && size > 0 ? .part(max(size - last, 0)..<size) : .impossible
        default: self = .all
        }
    }
}

/// Opens the browser page once.
public struct PageLink: Codable, Sendable {
    public var url: String
    public init(url: String) { self.url = url }
}
/// Where a player finds the sound of a recording, and what is missing in it.
public struct SoundLink: Codable, Sendable {
    public var url: String
    public var problems: [String]
    public init(url: String, problems: [String]) {
        self.url = url
        self.problems = problems
    }
}
public struct PageCode: Codable, Sendable { public var code: String }
public struct PageKey: Codable, Sendable {
    public var key: String
    public init(key: String) { self.key = key }
}
