import AforesaidCore
import Foundation
import Network

/// The local API. Listens on 127.0.0.1 only and answers nothing without the secret from `agent.json`.
@MainActor
final class Server {
    private let controller: Controller
    private let listener: NWListener
    private let token: String
    private var port: UInt16 = 0
    private var open = 0
    @MainActor private final class Request { var isComplete = false }

    init(controller: Controller) throws {
        self.controller = controller
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw APIError("No random numbers.") }
        token = bytes.map { String(format: "%02x", $0) }.joined()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        // Everything here is started on the main queue, so Network calls back on it.
        listener.newConnectionHandler = { @Sendable [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        listener.stateUpdateHandler = { @Sendable [weak self] state in MainActor.assumeIsolated { self?.changed(state) } }
        listener.start(queue: .main)
    }

    private func changed(_ state: NWListener.State) {
        switch state {
        case .ready:
            port = listener.port?.rawValue ?? 0
            let info = AgentInfo(port: port, token: token, pid: getpid())
            do { try controller.store.write(info, to: controller.store.agentFile) } catch { failed(error) }
        case .failed(let error): failed(error)  // a recording must go on without it
        default: break
        }
    }

    private func failed(_ error: any Error) {
        Log.server.error("The server does not work: \(Log.kind(error), privacy: .public)")
        controller.reportServerFailure(error.localizedDescription)
    }

    private func accept(_ c: NWConnection) {
        guard open < 32 else { return c.cancel() }
        open += 1
        c.stateUpdateHandler = { @Sendable [weak self] state in
            switch state {
            case .cancelled, .failed:
                c.stateUpdateHandler = nil
                c.cancel()
                MainActor.assumeIsolated { self?.open -= 1 }
            default: break
            }
        }
        c.start(queue: .main)
        // A client that never finishes its request is dropped. Answers may take longer: a check waits for the user.
        let request = Request()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if !request.isComplete { c.cancel() } }
        // An answer nobody fetches must not take up a place forever. The longest one waits for the user to allow the microphone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak c] in c?.cancel() }
        receive(c, Data(), request)
    }

    func stop() {
        listener.cancel()
        try? FileManager.default.removeItem(at: controller.store.agentFile)
    }

    private func receive(_ c: NWConnection, _ before: Data, _ request: Request) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { @Sendable [weak self] data, _, ended, error in
            let over = ended || error != nil
            MainActor.assumeIsolated { self?.received(c, before + (data ?? Data()), over: over, request) }
        }
    }

    private func received(_ c: NWConnection, _ all: Data, over: Bool, _ request: Request) {
        switch HTTPRequest.parse(all) {
        case .incomplete: if over { c.cancel() } else { receive(c, all, request) }
        case .invalid: send(c, 400, APIError("Bad request"))
        case .request(let r):
            request.isComplete = true
            guard r.isAllowed(port: port, token: token) else { return send(c, 403, APIError("Not allowed")) }
            answer(r, c)
        }
    }

    private func answer(_ r: HTTPRequest, _ c: NWConnection) {
        let parts = r.path.split(separator: "/").map { $0.removingPercentEncoding ?? "" }
        let finished: @MainActor (Result<Recording, any Error>) -> Void = { result in
            switch result {
            case .success(let m): self.send(c, 200, m)
            case .failure(let e): self.send(c, 409, APIError(e.localizedDescription))
            }
        }
        do {
            switch (r.method, parts) {
            case ("GET", ["v1", "status"]): send(c, 200, controller.status)
            case ("POST", ["v1", "start"]):
                send(c, 200, try controller.start(app: r.body.isEmpty ? nil : JSON.decoder.decode(StartRequest.self, from: r.body).app))
            case ("POST", ["v1", "stop"]): controller.stop(try recording(r), finished)
            case ("POST", ["v1", "discard"]): controller.stop(try recording(r), discard: true, finished)
            case ("POST", ["v1", "pause"]), ("POST", ["v1", "resume"]):
                try controller.setPaused(try recording(r), parts[1] == "pause") { self.send(c, 200, self.controller.status) }
            case ("POST", ["v1", "automatic"]):
                try controller.setAutomatic(JSON.decoder.decode(AutomaticRequest.self, from: r.body))
                send(c, 200, controller.status)
            case ("POST", ["v1", "apps"]):
                try controller.setApp(JSON.decoder.decode(AppRequest.self, from: r.body))
                send(c, 200, controller.status)
            case ("DELETE", _) where parts.count == 3 && parts[0] == "v1" && parts[1] == "apps":
                try controller.removeApp(parts[2])
                send(c, 200, controller.status)
            case ("POST", ["v1", "check"]): controller.check { self.send(c, 200, $0) }
            case ("POST", ["v1", "quit"]): send(c, 200, controller.status) { quitApp() }
            case ("GET", ["v1", "settings"]): send(c, 200, controller.settings)
            case ("GET", ["v1", "recordings"]): send(c, 200, try controller.store.list())
            case ("GET", _) where parts.count == 3 && parts[0] == "v1" && parts[1] == "recordings":
                send(c, 200, try controller.store.find(parts[2]))
            case ("DELETE", _) where parts.count == 3 && parts[0] == "v1" && parts[1] == "recordings":
                controller.delete(parts[2]) { result in
                    switch result {
                    case .success: self.send(c, 200, [String: String]())
                    case .failure(let e): self.send(c, 409, APIError(e.localizedDescription))
                    }
                }
            case ("POST", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "transcribe":
                try controller.jobs.add(parts[2])
                send(c, 200, controller.status)
            case ("POST", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "cancel":
                controller.jobs.cancel(parts[2]) { result in
                    switch result {
                    case .success: self.send(c, 200, self.controller.status)
                    case .failure(let e): self.send(c, 409, APIError(e.localizedDescription))
                    }
                }
            case ("POST", ["v1", "models", "download"]):
                try controller.jobs.download()
                send(c, 200, controller.status)
            default: send(c, 404, APIError("There is no \(r.method) \(r.path)"))
            }
        } catch { send(c, 409, APIError(error.localizedDescription)) }
    }

    private func recording(_ r: HTTPRequest) throws -> String { try JSON.decoder.decode(RecordingRequest.self, from: r.body).id }

    private func send(_ c: NWConnection, _ code: Int, _ value: some Encodable, then: @escaping @MainActor @Sendable () -> Void = {}) {
        guard let body = attempt(Log.server, "Encoding an answer", { try JSON.encoder.encode(value) }) else {
            return c.cancel()  // the command then reports an error, rather than an empty success
        }
        let head =
            "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
        c.send(
            content: Data(head.utf8) + body, isComplete: true,
            completion: .contentProcessed { @Sendable _ in
                c.cancel()
                MainActor.assumeIsolated { then() }
            })
    }
}
