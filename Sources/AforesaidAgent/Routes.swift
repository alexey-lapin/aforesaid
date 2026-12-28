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
                if let summary = change.summary, summary.command != nil || summary.automatic != nil {
                    try sawCommand(summary.commandBefore, key)
                }
                // Whoever can set it can run programs. A flaw in the page must not be enough for that, so the app itself asks the user.
                if let command = change.summary?.command, !command.isEmpty, key != access.secret {
                    let before = controller.settings.summary.command ?? ""
                    try controller.settings.summary.check(seen: change.summary?.commandBefore)
                    return try controller.approval.ask(.command(command)) { [self] result in
                        do {
                            try result.get()
                            try controller.setPreferences(.init(summary: .init(command: command, commandBefore: before)))
                            send(c, 200, controller.preferences)
                        } catch { send(c, 409, APIError(error.localizedDescription)) }
                    }
                }
                // This computer would contact it, also inside the user's own network.
                if let host = try change.modelHost.flatMap(ModelSet.checkedHost), host != controller.settings.modelHost,
                    key != access.secret
                {
                    return try controller.approval.ask(.modelHost(host)) { [self] result in
                        do {
                            try result.get()
                            try controller.setPreferences(.init(modelHost: host))
                            send(c, 200, controller.preferences)
                        } catch { send(c, 409, APIError(error.localizedDescription)) }
                    }
                }
                try controller.setPreferences(change)
                send(c, 200, controller.preferences)
            case ("GET", ["v1", "storage"]):
                answer(c) { [store = controller.store] in try await inBackground { store.use() } }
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
            case ("GET", ["v1", "summary-guide"]): send(c, 200, SummaryGuide())
            case ("POST", ["v1", "search"]):
                let request = try JSON.decoder.decode(SearchRequest.self, from: r.body), search: Search = controller.search
                answer(c) { try await search.find(request) }
            case ("POST", ["v1", "search", "rebuild"]):
                let search: Search = controller.search
                answer(c) {
                    try await search.rebuild()
                    return [String: String]()
                }
            case ("GET", ["v1", "languages"]): answer(c) { await AppleTranslation.languages() }
            case ("GET", ["v1", "programs"]): answer(c) { try await inBackground { installedPrograms() } }
            case ("GET", ["v1", "recordings"]): send(c, 200, try controller.store.list())
            case ("GET", ["v1", "people"]):
                answer(c) { [store = controller.store] in try await inBackground { try store.peopleList(samples: true) } }
            case ("GET", ["v1", "people", "export"]):
                answer(c) { [store = controller.store] in try await inBackground { try store.exportPeople() } }
            case ("POST", ["v1", "people", "import"]):
                guard let file = try? JSON.decoder.decode(PeopleFile.self, from: r.body) else {
                    throw APIError("This is not a file with people from Aforesaid.")
                }
                send(c, 200, try controller.importPeople(file))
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
                let sets = try controller.downloadModels(
                    r.body.isEmpty ? nil : JSON.decoder.decode(DownloadRequest.self, from: r.body).model)
                send(c, 200, ModelsAnswer(sets: sets, status: controller.status))
            case ("POST", ["v1", "models", "import"]):
                let finish: @MainActor (URL) -> Void = { [self] folder in
                    controller.importModels(from: folder) { [self] result in
                        do {
                            send(c, 200, ModelsAnswer(sets: try result.get(), status: controller.status))
                        } catch { send(c, 409, APIError(error.localizedDescription)) }
                    }
                }
                if let folder = try JSON.decoder.decode(ImportRequest.self, from: r.body).folder {
                    // The page cannot make the app read any folder it likes.
                    guard key == access.secret else { throw APIError("Only the command can name a folder.") }
                    return finish(URL(fileURLWithPath: folder))
                }
                try controller.approval.modelFolder { [self] folder in
                    if let folder { finish(folder) } else { send(c, 200, ModelsAnswer(sets: [], status: controller.status)) }
                }
            case ("DELETE", _) where parts.count == 3 && parts.starts(with: ["v1", "models"]):
                try controller.removeModel(parts[2])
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
            let store = controller.store, keeping = controller.settings.keeping, now = controller.today
            answer(c) { try await inBackground { try store.files(id, keeping, at: now) } }
        case ("GET", ["speakers"]):
            let store = controller.store, id = try store.find(id).id, live = controller.live.text(of: id)
            answer(c) { try await inBackground { try store.speakers(id, live: live) } }
        case ("POST", ["speakers"]):
            try controller.name(id, JSON.decoder.decode(SpeakerChange.self, from: r.body))
            send(c, 200, [String: String]())
        case ("GET", ["summary"]): send(c, 200, try controller.store.summary(try controller.store.find(id).id))
        case ("POST", ["summary"]):
            let id = try controller.store.find(id).id
            let request = r.body.isEmpty ? SummaryRequest() : try JSON.decoder.decode(SummaryRequest.self, from: r.body)
            if let text = request.text {
                try controller.summaries.keep(text, for: id)
            } else {
                try sawCommand(request.command, key)
                try controller.settings.summary.check(seen: request.command)
                try controller.summaries.add(id)
            }
            send(c, 200, try controller.store.summary(id))
        case ("POST", ["summary", "cancel"]):
            let id = try controller.store.find(id).id
            try controller.summaries.cancel(id)
            send(c, 200, try controller.store.summary(id))
        case ("GET", ["translations"]):
            let store = controller.store, id = try store.find(id).id, live = controller.live.text(of: id)
            let translations: Translations = controller.translations
            answer(c) {
                let wasWorking = translations.isWorking(on: id)  // then the last ones may not be in what was read
                var all = try await inBackground { try store.translations(id, live: live) }
                all.isWorking = wasWorking || translations.isWorking(on: id)
                all.problem = translations.problem(for: id, all)
                return all
            }
        case ("POST", ["translations"]):
            let wanted = try JSON.decoder.decode(TranslationRequest.self, from: r.body)
            try controller.translate(id, to: wanted.to, isLive: wanted.isLive)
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
            try controller.jobs.add(id, r.body.isEmpty ? nil : JSON.decoder.decode(TranscribeRequest.self, from: r.body).speech)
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

    /// An answer that takes a while.
    private func answer<T: Encodable>(_ c: NWConnection, _ work: @escaping @MainActor () async throws -> T) {
        Task {
            do { send(c, 200, try await work()) } catch { send(c, 409, APIError(error.localizedDescription)) }
        }
    }

    /// A page has to say which command it showed. The terminal shows none, so it may leave it out.
    private func sawCommand(_ command: String?, _ key: String) throws {
        guard command != nil || key == access.secret else { throw APIError("The request does not say which command was shown.") }
    }

    private func recording(_ r: HTTPRequest) throws -> String { try JSON.decoder.decode(RecordingRequest.self, from: r.body).id }
}

/// For work that reads many files, which would hold up the main thread.
func inBackground<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { c in
        DispatchQueue.global(qos: .userInitiated).async { c.resume(with: Result { try work() }) }
    }
}
