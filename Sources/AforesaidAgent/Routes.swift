import AforesaidCore
import Foundation
import Network

extension Server {
    /// The page itself, which holds no recordings, and the two things it cannot do with a key.
    func answerPage(_ r: HTTPRequest, _ c: NWConnection) {
        do {
            let path = String(r.path.prefix { $0 != "?" })
            switch r.method {
            case "POST" where path == "/page/key":
                let code = try JSON.decoder.decode(PageCode.self, from: r.body).code
                send(c, 200, PageKey(key: try access.key(for: code, at: ProcessInfo.processInfo.systemUptime)))
            case "GET" where path.hasPrefix("/audio/"):
                guard let id = access.recording(of: String(path.dropFirst(7))) else {
                    return send(c, 404, APIError("There is no such sound."))
                }
                controller.playback.file(id) { [self] result in
                    do {
                        let url = try result.get(), size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        send(c, Answer(code: 200, type: "audio/mp4", content: .file(url, ByteRange(r.headers["range"], size: size))))
                    } catch { send(c, 409, APIError(error.localizedDescription)) }
                }
            case "GET": send(c, try files.answer(path))
            default: send(c, 404, APIError("There is no \(r.method) \(path)"))
            }
        } catch { send(c, 409, APIError(error.localizedDescription)) }
    }

    /// The address of the page, good for one use.
    func pageLink() throws -> URL {
        let code = try access.newCode(at: ProcessInfo.processInfo.systemUptime)
        return URL(string: "http://127.0.0.1:\(port)/#code=\(code)")!
    }

    /// Needs a key.
    func answer(_ r: HTTPRequest, _ c: NWConnection) {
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
            case ("GET", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "transcript":
                let store = controller.store, id = try store.find(parts[2]).id
                guard let revision = store.transcripts(id).last else { throw APIError("\(id) has no transcript.") }
                send(c, 200, try store.transcript(id, revision))
            case ("POST", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "listen":
                controller.playback.file(parts[2]) { [self] result in
                    do {
                        _ = try result.get()
                        send(c, 200, PageLink(url: "/audio/" + (try access.link(to: parts[2]))))
                    } catch { send(c, 409, APIError(error.localizedDescription)) }
                }
            case ("POST", ["v1", "page"]):
                send(c, 200, PageLink(url: try pageLink().absoluteString))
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
}
