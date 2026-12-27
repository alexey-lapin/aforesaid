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
                let change = try JSON.decoder.decode(PreferencesRequest.self, from: r.body)
                // Whoever can set it can run programs. A flaw in the page must not be enough for that.
                if change.summary?.command != nil, key != access.secret {
                    throw APIError("For safety, a command can only be set in the terminal: aforesaid config --summary-command")
                }
                try controller.setPreferences(change)
                send(c, 200, controller.preferences)
            case ("GET", ["v1", "storage"]):
                DispatchQueue.global(qos: .userInitiated).async { @Sendable [store = controller.store] in
                    let use = store.use()
                    DispatchQueue.main.async { self.send(c, 200, use) }
                }
            case ("POST", ["v1", "show"]):
                let wanted = try JSON.decoder.decode(ShowRequest.self, from: r.body), store = controller.store
                let url =
                    switch wanted.folder {
                    case .models: store.models
                    case .recordings: store.recordings
                    case .recording: store.folder(try store.find(wanted.id ?? "").id)
                    }
                guard FileManager.default.fileExists(atPath: url.path) else { throw APIError("This folder does not exist yet.") }
                NSWorkspace.shared.open(url)
                send(c, 200, [String: String]())
            case ("GET", ["v1", "summary-tools"]): send(c, 200, SummaryTool.all.map(SummaryToolState.init))
            case ("POST", ["v1", "search"]):
                let request = try JSON.decoder.decode(SearchRequest.self, from: r.body), search: Search = controller.search
                Task {
                    do { self.send(c, 200, try await search.find(request)) } catch {
                        self.send(c, 409, APIError(error.localizedDescription))
                    }
                }
            case ("POST", ["v1", "search", "rebuild"]):
                let search: Search = controller.search
                Task {
                    do {
                        try await search.rebuild()
                        self.send(c, 200, [String: String]())
                    } catch { self.send(c, 409, APIError(error.localizedDescription)) }
                }
            case ("GET", ["v1", "languages"]):
                Task { self.send(c, 200, await AppleTranslation.languages()) }
            case ("GET", ["v1", "programs"]):
                DispatchQueue.global(qos: .userInitiated).async { @Sendable in
                    let programs = installedPrograms()
                    DispatchQueue.main.async { self.send(c, 200, programs) }
                }
            case ("GET", ["v1", "recordings"]): send(c, 200, try controller.store.list())
            case ("GET", ["v1", "people"]):
                DispatchQueue.global(qos: .userInitiated).async { @Sendable [store = controller.store] in
                    let people = Result { try store.peopleList(samples: true) }
                    DispatchQueue.main.async {
                        do { self.send(c, 200, try people.get()) } catch { self.send(c, 409, APIError(error.localizedDescription)) }
                    }
                }
            case (_, _) where parts.count > 2 && parts.starts(with: ["v1", "people"]):
                switch (r.method, Array(parts[3...])) {
                case ("POST", []): try controller.rename(person: parts[2], JSON.decoder.decode(PersonChange.self, from: r.body).name)
                case ("POST", ["merge"]):
                    try controller.merge(person: parts[2], into: JSON.decoder.decode(MergeRequest.self, from: r.body).into)
                case ("DELETE", []): try controller.forget(person: parts[2])
                default: return send(c, 404, APIError("There is no \(r.method) \(r.path)"))
                }
                send(c, 200, try controller.store.peopleList())
            case ("POST", ["v1", "page"]):
                send(c, 200, PageLink(url: try pageLink().absoluteString))
            case ("POST", ["v1", "models", "download"]):
                try controller.downloadModels()
                send(c, 200, controller.status)
            case (_, _) where parts.count > 2 && parts.starts(with: ["v1", "recordings"]):
                try answerRecording(parts[2], Array(parts[3...]), r, c, key: key, request)
            default: send(c, 404, APIError("There is no \(r.method) \(r.path)"))
            }
        } catch { send(c, 409, APIError(error.localizedDescription)) }
    }

    /// Everything about one recording. `rest` is the path after its ID.
    private func answerRecording(_ id: String, _ rest: [String], _ r: HTTPRequest, _ c: NWConnection, key: String, _ request: Request)
        throws
    {
        switch (r.method, rest) {
        case ("GET", []):
            send(c, 200, try controller.store.find(id))
        case ("POST", []):
            send(c, 200, try controller.change(id, JSON.decoder.decode(RecordingChange.self, from: r.body)))
        case ("GET", ["files"]):
            DispatchQueue.global(qos: .userInitiated).async {
                @Sendable [store = controller.store, keeping = controller.settings.keeping, now = controller.today] in
                let files = Result { try store.files(id, keeping, at: now) }
                DispatchQueue.main.async {
                    do { self.send(c, 200, try files.get()) } catch { self.send(c, 409, APIError(error.localizedDescription)) }
                }
            }
        case ("GET", ["speakers"]):
            // Reads whole transcripts.
            let id = try controller.store.find(id).id
            DispatchQueue.global(qos: .userInitiated).async { @Sendable [store = controller.store, live = controller.live.text(of: id)] in
                let speakers = Result { try store.speakers(id, live: live) }
                DispatchQueue.main.async {
                    do { self.send(c, 200, try speakers.get()) } catch { self.send(c, 409, APIError(error.localizedDescription)) }
                }
            }
        case ("POST", ["speakers"]):
            try controller.name(id, JSON.decoder.decode(SpeakerChange.self, from: r.body))
            send(c, 200, [String: String]())
        case ("GET", ["summary"]): send(c, 200, try controller.store.summary(try controller.store.find(id).id))
        case ("POST", ["summary"]):
            let id = try controller.store.find(id).id
            if !r.body.isEmpty, let text = try JSON.decoder.decode(SummaryRequest.self, from: r.body).text {
                try controller.summaries.keep(text, for: id)
            } else {
                try controller.summaries.add(id)
            }
            send(c, 200, try controller.store.summary(id))
        case ("POST", ["summary", "cancel"]):
            let id = try controller.store.find(id).id
            try controller.summaries.cancel(id)
            send(c, 200, try controller.store.summary(id))
        case ("GET", ["translations"]):
            // Reads whole transcripts.
            let id = try controller.store.find(id).id, live = controller.live.text(of: id)
            DispatchQueue.global(qos: .userInitiated).async { @Sendable [store = controller.store] in
                let all = Result { try store.translations(id, live: live) }
                DispatchQueue.main.async {
                    do {
                        var all = try all.get()
                        all.isWorking = self.controller.translations.isWorking(on: id)
                        all.problem = self.controller.translations.problem(for: id, all)
                        self.send(c, 200, all)
                    } catch { self.send(c, 409, APIError(error.localizedDescription)) }
                }
            }
        case ("POST", ["translations"]):
            let to = try JSON.decoder.decode(TranslationRequest.self, from: r.body).to
            try controller.translate(id, to: to)
            send(c, 200, [String: String]())
        case ("GET", ["live"]):
            send(c, 200, controller.live.text(of: try controller.store.find(id).id))
        case ("GET", ["live", "events"]):
            try follow(try controller.store.find(id).id, c, request)
        case ("DELETE", []):
            controller.delete(id) { result in
                switch result {
                case .success:
                    self.access.forget(id)
                    self.send(c, 200, [String: String]())
                case .failure(let e): self.send(c, 409, APIError(e.localizedDescription))
                }
            }
        case ("GET", _) where rest.count == 2 && rest[0] == "transcripts":
            let store = controller.store, id = try store.find(id).id
            guard let revision = Int(rest[1]), store.transcripts(id).contains(revision) else {
                throw APIError("\(id) has no transcript \(rest[1]).")
            }
            send(c, 200, try store.transcript(id, revision))
        case ("POST", ["listen"]):
            let id = try controller.store.find(id).id
            controller.playback.file(id) { [self] result in
                do {
                    let sound = try result.get()
                    send(c, 200, SoundLink(url: "/audio/" + (try access.link(to: id, for: key)), problems: sound.problems))
                } catch { send(c, 409, APIError(error.localizedDescription)) }
            }
        case ("POST", ["transcribe"]):
            try controller.jobs.add(id)
            send(c, 200, controller.status)
        case ("POST", ["cancel"]):
            controller.jobs.cancel(id) { result in
                switch result {
                case .success: self.send(c, 200, self.controller.status)
                case .failure(let e): self.send(c, 409, APIError(e.localizedDescription))
                }
            }
        default: send(c, 404, APIError("There is no \(r.method) \(r.path)"))
        }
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
            case .translated(let lines): if !lines.isEmpty { stream?.send("translated", lines) }
            case .quiet: stream?.beat()
            case .end: stream?.end()
            }
        }
        if accepted { request.onClose = { [weak live] in live?.forget(watcher) } }
        if !accepted { send(c, 409, APIError("There is no live text to follow, or too many pages follow it.")) }
    }

    private func recording(_ r: HTTPRequest) throws -> String { try JSON.decoder.decode(RecordingRequest.self, from: r.body).id }
}
