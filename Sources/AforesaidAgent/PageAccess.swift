import AforesaidCore
import Foundation

/// Who may use the local API. The command reads the secret from `agent.json`. A browser page cannot, so it gets a code that
/// works once, and exchanges it for a key of its own. Everything ends when the app does.
struct PageAccess {
    private struct Code {
        var text: String
        var until: Double
    }
    private var codes: [Code] = []
    private var keys: Set<String> = []
    private var links: [String: String] = [:]
    let secret: String

    init() throws { secret = try Self.random() }

    /// Goes into the address, so it is only good for a minute and for one use.
    mutating func newCode(at time: Double) throws -> String {
        codes.removeAll { $0.until < time }
        let code = try Self.random()
        codes.append(Code(text: code, until: time + 60))
        return code
    }

    mutating func key(for code: String, at time: Double) throws -> String {
        guard let i = codes.firstIndex(where: { $0.text == code && $0.until >= time }) else {
            throw APIError("This link was used already or is too old. Open the page from the menu bar again.")
        }
        codes.remove(at: i)
        let key = try Self.random()
        keys.insert(key)
        return key
    }

    func allows(_ request: HTTPRequest) -> Bool { request.bears(secret) || keys.contains { request.bears($0) } }

    /// An address for the sound of one recording. Players cannot send a key, so the address itself is the secret.
    mutating func link(to recording: String) throws -> String {
        if let old = links.first(where: { $0.value == recording }) { return old.key }
        let link = try Self.random()
        links[link] = recording
        return link
    }
    func recording(of link: String) -> String? { links[link] }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw APIError("No random numbers.") }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
