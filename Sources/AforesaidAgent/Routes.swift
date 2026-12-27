import AforesaidCore
import AppKit
import Foundation
import Network

extension Server {
    /// The page itself, which holds no recordings, and the two things it cannot do with a key.
    func answerPage(_ r: HTTPRequest, _ c: NWConnection, _ request: Request) {
        do {
            let path = String(r.path.prefix { $0 != "?" })
            switch r.method {
            case "POST" where path == "/page/key":
                let code = try JSON.decoder.decode(PageCode.self, from: r.body).code
                send(c, 200, PageKey(key: try access.key(for: code, at: PageAccess.now)))
            case "GET" where path.hasPrefix("/audio/"):
                guard let id = access.recording(of: String(path.dropFirst(7)), at: PageAccess.now) else {
                    return send(c, 404, APIError("There is no such sound."))
                }
                // Before waiting for the sound, so that waiting players do not take the places of everything else.
                guard reserve(request) else { return send(c, 503, APIError("Too many players are open.")) }
                controller.playback.file(id) { [self] result in
                    do {
                        let url = try result.get().url, size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        send(
                            c, Answer(code: 200, type: "audio/mp4", content: .file(url, ByteRange(r.headers["range"], size: size))), request
                        )
                    } catch { send(c, 409, APIError(error.localizedDescription)) }
                }
            case "GET": send(c, try files.answer(path), request)
            default: send(c, 404, APIError("There is no \(r.method) \(path)"))
            }
        } catch { send(c, 409, APIError(error.localizedDescription)) }
    }

    /// The address of the page, good for one use.
    func pageLink() throws -> URL {
        guard port != 0 else { throw APIError("Aforesaid is still starting. Try again in a moment.") }
        let code = try access.newCode(at: PageAccess.now)
        return URL(string: "http://127.0.0.1:\(port)/#code=\(code)")!
    }

    /// Needs a key.
    func answer(_ r: HTTPRequest, _ c: NWConnection, key: String, _ request: Request) {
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
            case ("GET", ["v1", "settings"]): send(c, 200, controller.preferences)
            case ("POST", ["v1", "settings"]):
                try controller.setPreferences(JSON.decoder.decode(PreferencesRequest.self, from: r.body))
                send(c, 200, controller.preferences)
            case ("GET", ["v1", "storage"]):
                DispatchQueue.global(qos: .userInitiated).async { @Sendable [store = controller.store] in
                    let use = store.use()
                    DispatchQueue.main.async { self.send(c, 200, use) }
                }
            case ("POST", ["v1", "show"]):
                let folder = try JSON.decoder.decode(ShowRequest.self, from: r.body).folder
                let url = folder == .models ? controller.store.models : controller.store.recordings
                guard FileManager.default.fileExists(atPath: url.path) else { throw APIError("This folder does not exist yet.") }
                NSWorkspace.shared.open(url)
                send(c, 200, [String: String]())
            case ("GET", ["v1", "programs"]):
                DispatchQueue.global(qos: .userInitiated).async { @Sendable in
                    let programs = installedPrograms()
                    DispatchQueue.main.async { self.send(c, 200, programs) }
                }
            case ("GET", ["v1", "recordings"]): send(c, 200, try controller.store.list())
            case ("GET", _) where parts.count == 3 && parts[0] == "v1" && parts[1] == "recordings":
                send(c, 200, try controller.store.find(parts[2]))
            case ("GET", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "live":
                send(c, 200, controller.live.text(of: try controller.store.find(parts[2]).id))
            case ("GET", _) where parts.count == 5 && parts[0] == "v1" && parts[1] == "recordings" && parts[3...] == ["live", "events"]:
                try follow(try controller.store.find(parts[2]).id, c, request)
            case ("DELETE", _) where parts.count == 3 && parts[0] == "v1" && parts[1] == "recordings":
                controller.delete(parts[2]) { result in
                    switch result {
                    case .success:
                        self.access.forget(parts[2])
                        self.send(c, 200, [String: String]())
                    case .failure(let e): self.send(c, 409, APIError(e.localizedDescription))
                    }
                }
            case ("GET", _) where parts.count == 5 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "transcripts":
                let store = controller.store, id = try store.find(parts[2]).id
                guard let revision = Int(parts[4]), store.transcripts(id).contains(revision) else {
                    throw APIError("\(id) has no transcript \(parts[4]).")
                }
                send(c, 200, try store.transcript(id, revision))
            case ("POST", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "recordings" && parts[3] == "listen":
                let id = try controller.store.find(parts[2]).id
                controller.playback.file(id) { [self] result in
                    do {
                        let sound = try result.get()
                        send(c, 200, SoundLink(url: "/audio/" + (try access.link(to: id, for: key)), problems: sound.problems))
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
                try controller.downloadModels()
                send(c, 200, controller.status)
            default: send(c, 404, APIError("There is no \(r.method) \(r.path)"))
            }
        } catch { send(c, 409, APIError(error.localizedDescription)) }
    }

    /// Live text as it is spoken, until the recording is over.
    private func follow(_ id: String, _ c: NWConnection, _ request: Request) throws {
        guard controller.live.isBusy else { throw APIError("There is no live text right now.") }
        guard reserve(request) else { return send(c, 503, APIError("Too many pages are open.")) }
        let watcher = UUID()
        var stream: EventStream?
        let live: Live = controller.live
        let accepted = live.watch(id, watcher) { [weak live] event in
            guard !request.isClosed else {
                live?.forget(watcher)
                return
            }
            if stream == nil { stream = EventStream(c) }
            switch event {
            case .all(let text): stream?.send("all", text)
            case .segment(let part): stream?.send("segment", part)
            case .quiet: stream?.beat()
            case .end: stream?.end()
            }
        }
        if accepted { request.onClose = { [weak live] in live?.forget(watcher) } }
        if !accepted { send(c, 409, APIError("There is no live text to follow, or too many pages follow it.")) }
    }

    private func recording(_ r: HTTPRequest) throws -> String { try JSON.decoder.decode(RecordingRequest.self, from: r.body).id }
}
