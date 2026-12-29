import AforesaidCore
import Foundation
import Network

/// The local API. Listens on 127.0.0.1 only and gives no recording or setting to anyone without a key.
/// What it answers is in `Routes`.
@MainActor
final class Server {
    let controller: Controller
    var access: PageAccess
    let files: WebFiles
    private var listener: NWListener
    /// Another program may have it by now.
    private var isLastPort = false
    private(set) var port: UInt16 = 0
    private(set) var open = 0
    /// Players may take all places but these, so that a recording can always be stopped.
    private(set) var streams = 0
    private static let places = 32, forStreams = 24
    @MainActor final class Request {
        var isComplete = false
        var isStream = false
        var isClosed = false
        var onClose: @MainActor () -> Void = {}
    }

    init(controller: Controller, files: WebFiles) throws {
        self.controller = controller
        self.files = files
        access = try PageAccess()
        // A browser remembers how the page looks by its address, so the last port is taken again if it is free.
        let last = (try? Data(contentsOf: controller.store.portFile)).flatMap { try? JSON.decoder.decode(UInt16.self, from: $0) }
        isLastPort = last != nil
        listener = try Self.listener(last.flatMap(NWEndpoint.Port.init) ?? .any)
        listen()
    }

    private static func listener(_ port: NWEndpoint.Port) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        parameters.allowLocalEndpointReuse = true  // also right after the last run
        return try NWListener(using: parameters)
    }

    private func listen() {
        // Everything here is started on the main queue, so Network calls back on it.
        listener.newConnectionHandler = { @Sendable [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        listener.stateUpdateHandler = { @Sendable [weak self] state in MainActor.assumeIsolated { self?.changed(state) } }
        listener.start(queue: .main)
    }

    private func changed(_ state: NWListener.State) {
        switch state {
        case .ready:
            port = listener.port?.rawValue ?? 0
            let info = AgentInfo(port: port, token: access.secret, pid: getpid())
            do { try controller.store.write(info, to: controller.store.agentFile) } catch { failed(error) }
            attempt(Log.server, "remembering the port") { try controller.store.write(port, to: controller.store.portFile) }
        case .failed where isLastPort:
            isLastPort = false
            listener.cancel()
            do {
                listener = try Self.listener(.any)
                listen()
            } catch { failed(error) }
        case .failed(let error): failed(error)  // a recording must go on without it
        default: break
        }
    }

    private func failed(_ error: any Error) {
        Log.server.error("The server does not work: \(Log.kind(error), privacy: .public)")
        controller.reportServerFailure(error.localizedDescription)
    }

    private func accept(_ c: NWConnection) {
        guard open < Self.places else { return c.cancel() }
        open += 1
        let request = Request()
        c.stateUpdateHandler = { @Sendable [weak self] state in
            switch state {
            case .cancelled, .failed:
                c.stateUpdateHandler = nil
                c.cancel()
                MainActor.assumeIsolated {
                    self?.open -= 1
                    request.isClosed = true
                    request.onClose()
                    if request.isStream { self?.streams -= 1 }
                }
            default: break
            }
        }
        c.start(queue: .main)
        // A client that never finishes its request is dropped. Answers may take longer: a check waits for the user.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if !request.isComplete { c.cancel() } }
        // An answer nobody fetches must not take up a place forever. The longest one waits for the user to allow the microphone.
        // A file being sent has its own limit, because someone may listen for hours.
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak c] in if !request.isStream { c?.cancel() } }
        receive(c, Data(), request)
    }

    /// Takes a place for sending a file, until the connection closes. A connection that is closed already gets none, because
    /// nobody would give it back.
    func reserve(_ request: Request) -> Bool {
        if request.isClosed { return false }
        if request.isStream { return true }
        guard streams < Self.forStreams else { return false }
        request.isStream = true
        streams += 1
        return true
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
        let parsed = HTTPRequest.parse(all) { [self] in
            $0.path == "/v1/people/import" && $0.isLocal(port: port) && access.key(of: $0, at: PageAccess.now) != nil
        }
        switch parsed {
        case .incomplete: if over { c.cancel() } else { receive(c, all, request) }
        case .invalid: send(c, 400, APIError("Bad request"))
        case .request(let r):
            request.isComplete = true
            guard r.isLocal(port: port) else { return send(c, 403, APIError("Not allowed")) }
            if r.path.hasPrefix("/v1/") {
                guard let key = access.key(of: r, at: PageAccess.now) else { return send(c, 403, APIError("Not allowed")) }
                answer(r, c, key: key, request)
            } else {
                answerPage(r, c, request)
            }
        }
    }

    func send(_ c: NWConnection, _ code: Int, _ value: some Encodable, then: @escaping @MainActor @Sendable () -> Void = {}) {
        guard let answer = attempt(Log.server, "Encoding an answer", { try Answer.json(code, value) }) else {
            return c.cancel()  // the command then reports an error, rather than an empty success
        }
        send(c, answer, then: then)
    }

    /// A file needs its `request`, which then no longer ends after five minutes.
    func send(_ c: NWConnection, _ answer: Answer, _ request: Request? = nil, then: @escaping @MainActor @Sendable () -> Void = {}) {
        switch answer.content {
        case .data(let body):
            c.send(
                content: Answer.head(answer.code, answer.type, body.count) + body, isComplete: true,
                completion: .contentProcessed { @Sendable _ in
                    c.cancel()
                    MainActor.assumeIsolated { then() }
                })
        case .file(let url, let range):
            guard let request, reserve(request) else { return send(c, 503, APIError("Too many players are open.")) }
            guard let sender = attempt(Log.server, "Opening a file", { try FileSender(url, range, type: answer.type, to: c) }) else {
                return send(c, 404, APIError("The file cannot be read."))
            }
            sender.start()
        }
    }
}
