import AforesaidCore
import AppKit
import ArgumentParser
import Foundation

func note(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

struct NotRunning: Error {}

/// Talks to the agent. Exit codes: 0 worked, 1 failed, 2 Aforesaid is not running, 64 wrong usage.
enum Client {
    static let store = Store.standard

    /// The app bundle this tool was installed with.
    /// Written only in the app's Info.plist.
    static var version: String {
        bundle.flatMap { Bundle(url: $0) }?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "not inside the app"
    }

    static var bundle: URL? {
        var url = URL(fileURLWithPath: Bundle.main.executablePath ?? "").resolvingSymlinksInPath()
        while url.path != "/" {
            if url.pathExtension == "app" { return url }
            url.deleteLastPathComponent()
        }
        return nil
    }

    private static func request(_ method: String, _ path: String, timeout: Double) throws -> URLRequest {
        guard let data = try? Data(contentsOf: store.agentFile), let info = try? JSON.decoder.decode(AgentInfo.self, from: data),
            kill(info.pid, 0) == 0
        else { throw NotRunning() }
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(info.port)/v1/\(path)")!, timeoutInterval: timeout)
        r.httpMethod = method
        r.setValue("Bearer \(info.token)", forHTTPHeaderField: "Authorization")
        return r
    }

    /// An ID as a part of a path.
    static func escaped(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! }

    static func call<T: Decodable>(
        _ method: String, _ path: String, body: (any Encodable)? = nil, timeout: Double = 60, as: T.Type = T.self
    ) async throws -> T {
        var r = try request(method, path, timeout: timeout)
        if let body { r.httpBody = try JSON.encoder.encode(body) }
        let answer: Data, response: URLResponse
        do { (answer, response) = try await URLSession(configuration: .ephemeral).data(for: r) } catch let e as URLError {
            if e.code == .timedOut {
                throw APIError("Aforesaid did not answer in time. If macOS is asking for a permission, answer it and try again.")
            }
            if e.code == .cannotConnectToHost { throw NotRunning() }
            throw e
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw (try? JSON.decoder.decode(APIError.self, from: answer)) ?? APIError("Aforesaid gave an unexpected answer.")
        }
        return try JSON.decoder.decode(T.self, from: answer)
    }

    /// Calls `event` for each piece of news until the app has no more.
    static func follow(_ path: String, _ event: (_ name: String, _ data: Data) throws -> Void) async throws {
        let r = try request("GET", path, timeout: 60)  // the app says something at least every 15 seconds
        let (bytes, response) = try await URLSession(configuration: .ephemeral).bytes(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            var answer = Data()
            for try await b in bytes { answer.append(b) }
            throw (try? JSON.decoder.decode(APIError.self, from: answer)) ?? APIError("Aforesaid gave an unexpected answer.")
        }
        var name = ""
        for try await line in bytes.lines {
            if line.hasPrefix("event: ") { name = String(line.dropFirst(7)) }
            if line.hasPrefix("data: ") { try event(name, Data(line.dropFirst(6).utf8)) }
        }
    }

    /// Starts the agent through LaunchServices, so that macOS checks Aforesaid's own permissions.
    static func launch() async throws {
        guard let bundle else { throw APIError("The Aforesaid app was not found next to this command.") }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.createsNewApplicationInstance = true
        if let home = ProcessInfo.processInfo.environment["AFORESAID_HOME"] { c.environment = ["AFORESAID_HOME": home] }
        _ = try await NSWorkspace.shared.openApplication(at: bundle, configuration: c)
        let end = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < end {
            if let _: AgentStatus = try? await call("GET", "status", timeout: 2) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw APIError("Aforesaid did not start within ten seconds.")
    }

    static func run(_ work: () async throws -> Void) async throws {
        do { try await work() } catch is NotRunning {
            note("Aforesaid is not running. Start it with: aforesaid launch")
            throw ExitCode(2)
        } catch let e as ExitCode { throw e } catch {
            note(error.localizedDescription)
            throw ExitCode(1)
        }
    }
}

func printJSON(_ value: some Encodable) throws { print(String(decoding: try JSON.encoder.encode(value), as: UTF8.self)) }

func length(_ seconds: Double) -> String {
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

func confirm(_ question: String) -> Bool {
    guard isatty(STDIN_FILENO) == 1 else {
        note("This needs --yes when it is not run by hand.")
        return false
    }
    print(question + " [y/N] ", terminator: "")
    return ["y", "yes"].contains((readLine() ?? "").lowercased())
}
