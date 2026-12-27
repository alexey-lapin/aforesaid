import AforesaidCore
import Foundation

/// Who may use the local API. The command reads the secret from `agent.json`. A browser page cannot, so it gets a code that
/// works once, and exchanges it for a key of its own. A key nobody uses for half a day ends, and all end with the app.
struct PageAccess {
    static let codeLife = 60.0, keyLife = 12 * 3600.0
    /// Seconds that also pass while the Mac sleeps.
    static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    private struct Link {
        var recording: String
        var key: String
    }
    private var codes: [String: Double] = [:]
    /// Until when each key works.
    private var keys: [String: Double] = [:]
    private var links: [String: Link] = [:]
    let secret: String

    init() throws {
        secret = try Self.random()
        keys[secret] = .infinity
    }

    /// Goes into the address, so it is only good for a minute and for one use.
    mutating func newCode(at time: Double) throws -> String {
        codes = codes.filter { $0.value >= time }
        let code = try Self.random()
        codes[code] = time + Self.codeLife
        return code
    }

    mutating func key(for code: String, at time: Double) throws -> String {
        guard let until = codes.removeValue(forKey: code), until >= time else {
            throw APIError("This link was used already or is too old. Open the page from the menu bar again.")
        }
        let key = try Self.random()
        keys[key] = time + Self.keyLife
        return key
    }

    /// The key that a request carries, if it works. Using it keeps it alive.
    mutating func key(of request: HTTPRequest, at time: Double) -> String? {
        keys = keys.filter { $0.value >= time }
        links = links.filter { keys[$0.value.key] != nil }
        guard let key = keys.keys.first(where: { request.bears($0) }) else { return nil }
        keys[key]! = max(keys[key]!, time + Self.keyLife)
        return key
    }

    /// An address for the sound of one recording. Players cannot send a key, so the address itself is the secret. It works as
    /// long as the key it was given to.
    mutating func link(to recording: String, for key: String) throws -> String {
        if let old = links.first(where: { $0.value.recording == recording && $0.value.key == key }) { return old.key }
        let link = try Self.random()
        links[link] = Link(recording: recording, key: key)
        return link
    }
    mutating func recording(of link: String, at time: Double) -> String? {
        guard let found = links[link], let until = keys[found.key], until >= time else { return nil }
        keys[found.key]! = max(until, time + Self.keyLife)
        return found.recording
    }
    /// After a recording was deleted.
    mutating func forget(_ recording: String) { links = links.filter { $0.value.recording != recording } }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw APIError("No random numbers.") }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
