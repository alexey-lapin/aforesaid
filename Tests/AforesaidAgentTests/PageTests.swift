import AVFoundation
import AforesaidCore
import Foundation
import Network
import Testing

@testable import AforesaidAgent

@Suite struct PageAccessTests {
    fileprivate func request(_ key: String) -> HTTPRequest {
        guard case .request(let r) = HTTPRequest.parse(Data("GET /v1/status HTTP/1.1\r\nAuthorization: Bearer \(key)\r\n\r\n".utf8)) else {
            preconditionFailure()
        }
        return r
    }

    @Test func aCodeWorksOnceAndNotForLong() throws {
        var access = try PageAccess()
        let code = try access.newCode(at: 100)
        #expect(access.key(of: request(code), at: 100) == nil)
        let key = try access.key(for: code, at: 159)
        #expect(access.key(of: request(key), at: 159) == key && access.key(of: request("x"), at: 159) == nil)
        #expect(access.key(of: request(access.secret), at: 159) == access.secret)
        #expect(throws: APIError.self) { try access.key(for: code, at: 159) }
        let late = try access.newCode(at: 200)
        #expect(throws: APIError.self) { try access.key(for: late, at: 261) }
        #expect(throws: APIError.self) { try access.key(for: "", at: 200) }
    }
}

extension PageAccessTests {
    @Test func anUnusedKeyEndsAndItsLinksWithIt() throws {
        var access = try PageAccess()
        let key = try access.key(for: access.newCode(at: 0), at: 0)
        let link = try access.link(to: "a", for: key), other = try access.link(to: "a", for: access.secret), day = 24 * 3600.0
        #expect(access.recording(of: link, at: PageAccess.keyLife - 1) == "a")  // listening keeps it alive
        #expect(access.key(of: request(key), at: PageAccess.keyLife + 1) == key)
        #expect(access.recording(of: link, at: 2 * day) == nil)
        #expect(access.key(of: request(key), at: 2 * day) == nil)
        #expect(access.recording(of: other, at: 2 * day) == "a")
        access.forget("a")
        #expect(access.recording(of: other, at: 2 * day) == nil)
    }
}

/// The real server, asked over the network of this Mac.
@MainActor @Suite struct ServerTests {
    private struct Site {
        var desk: Desk
        var server: Server
        var port: UInt16
        func ask(_ method: String, _ path: String, key: String? = nil, body: String = "", _ headers: [String: String] = [:]) async throws
            -> (HTTPURLResponse, Data)
        {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            r.httpMethod = method
            if !body.isEmpty { r.httpBody = Data(body.utf8) }
            if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            for (name, value) in headers { r.setValue(value, forHTTPHeaderField: name) }
            let (data, response) = try await URLSession.shared.data(for: r)
            return (try #require(response as? HTTPURLResponse), data)
        }
    }

    private func site(page: Bool = true) async throws -> Site {
        let desk = try Desk(transcribe: false)
        let web = desk.store.root.appendingPathComponent("web")
        if page {
            try FileManager.default.createDirectory(at: web.appendingPathComponent("assets"), withIntermediateDirectories: true)
            try Data("<page>".utf8).write(to: web.appendingPathComponent("index.html"))
            try Data("code".utf8).write(to: web.appendingPathComponent("assets/a.js"))
            try Data("private".utf8).write(to: desk.store.root.appendingPathComponent("secret.json"))
        }
        let server = try Server(controller: desk.controller, files: WebFiles(web))
        try await desk.wait("the server listens") { server.port != 0 }
        return Site(desk: desk, server: server, port: server.port)
    }

    @Test func thePageGetsItsOwnKeyWithTheCode() async throws {
        let s = try await site()
        defer { s.server.stop() }
        #expect(try await s.ask("GET", "/v1/recordings").0.statusCode == 403)
        let link = try s.server.pageLink()
        let code = try #require(link.fragment?.dropFirst("code=".count))
        let (first, data) = try await s.ask("POST", "/page/key", body: "{\"code\":\"\(code)\"}")
        #expect(first.statusCode == 200)
        let key = try JSON.decoder.decode(PageKey.self, from: data).key
        #expect(try await s.ask("GET", "/v1/recordings", key: key).0.statusCode == 200)
        #expect(try await s.ask("POST", "/page/key", body: "{\"code\":\"\(code)\"}").0.statusCode == 409)
        #expect(try await s.ask("GET", "/v1/recordings", key: key, ["Origin": "http://evil.example"]).0.statusCode == 403)
        #expect(try await s.ask("GET", "/", ["Origin": "http://evil.example"]).0.statusCode == 403)
    }

    @Test func theAddressStaysUnlessSomeoneElseHasIt() async throws {
        var s = try await site()
        #expect(try await s.ask("GET", "/").0.statusCode == 200)
        var again = s.server
        // Other tests start servers at the same time, and one of them can get the address while it is free.
        for _ in 1...5 {
            s = Site(desk: s.desk, server: again, port: again.port)
            again.stop()
            again = try Server(controller: s.desk.controller, files: s.server.files)
            try await s.desk.wait("the server listens again") { again.port != 0 }
            if again.port == s.port { break }
        }
        #expect(again.port == s.port)
        // The first one still has it.
        let other = try Server(controller: s.desk.controller, files: s.server.files)
        try await s.desk.wait("the other server listens") { other.port != 0 }
        #expect(other.port != s.port)
        #expect(try await s.ask("GET", "/").0.statusCode == 200)
        again.stop()
        other.stop()
    }

    @Test func liveTextArrivesAsItIsSpoken() async throws {
        let s = try await site(), key = s.server.access.secret
        defer { s.server.stop() }
        #expect(try await s.ask("GET", "/v1/recordings/latest/live/events", key: key).0.statusCode == 409)
        try s.desk.controller.setPreferences(.init(live: true))
        let id = try s.desk.controller.start().id, engine = try #require(s.desk.engines.last)
        #expect(try await s.ask("GET", "/v1/recordings/\(id)/live/events").0.statusCode == 403)
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(s.port)/v1/recordings/\(id)/live/events")!)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await URLSession.shared.bytes(for: r)
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") == "text/event-stream")
        #expect(s.server.streams == 1)
        var lines = bytes.lines.makeAsyncIterator()
        #expect(try await lines.next() == "event: all")
        #expect(try await lines.next() == #"data: {"segments":[]}"#)
        let line = try JSON.decoder.decode(
            Transcript.Line.self, from: Data(#"{"id":1,"track":"mic","speaker":"you","start":1,"end":2,"text":"Hello\nyou."}"#.utf8))
        let part = LiveSegment(track: "mic", from: 0.5, end: 2, state: .speaking, lines: [line])
        engine.say(.init(live: part))
        #expect(try await lines.next() == "event: segment")
        let data = try #require(try await lines.next())
        #expect(try JSON.decoder.decode(LiveSegment.self, from: Data(data.dropFirst(6).utf8)) == part)  // on one line, whatever was said
        s.desk.controller.stop(id, discard: true)
        s.desk.recorders.last!.finish()
        #expect(try await lines.next() == "event: end")
        #expect(try await lines.next() == "data: {}")
        #expect(try await lines.next() == nil)
        try await s.desk.wait("the place is free again") { s.server.streams == 0 }
    }

    @Test func anAddressForModelsFromThePageWaitsForTheUser() async throws {
        let s = try await site(), code = try #require(try s.server.pageLink().fragment?.dropFirst("code=".count))
        defer { s.server.stop() }
        let key = try JSON.decoder.decode(PageKey.self, from: try await s.ask("POST", "/page/key", body: "{\"code\":\"\(code)\"}").1).key
        func send(_ host: String, _ key: String) async throws -> Int {
            try await s.ask("POST", "/v1/settings", key: key, body: "{\"modelHost\":\"\(host)\"}").0.statusCode
        }
        func host() -> String? { s.desk.controller.settings.modelHost }
        async let refused = send("A.example/hf/", key)
        try await s.desk.wait("the question") { s.desk.questions.count == 1 }
        #expect(host() == nil && s.desk.questions[0].command == "https://a.example/hf")  // as it will be used
        s.desk.questions[0].answer(false)
        #expect(try await refused == 409 && host() == nil)
        async let allowed = send("https://a.example/hf", key)
        try await s.desk.wait("the question") { s.desk.questions.count == 2 }
        s.desk.questions[1].answer(true)
        #expect(try await allowed == 200 && host() == "https://a.example/hf")
        // Neither what is set already, nor the way back, nor the command needs a question.
        #expect(try await send("a.example/hf", key) == 200 && host() == "https://a.example/hf")
        #expect(try await send("", key) == 200 && host() == nil)
        #expect(try await send("https://b.example", s.server.access.secret) == 200 && host() == "https://b.example")
        #expect(try await send("http://b.example", key) == 409 && s.desk.questions.count == 2)
        let both = #"{"modelHost":"https://c.example","live":false}"#
        #expect(try await s.ask("POST", "/v1/settings", key: key, body: both).0.statusCode == 409 && s.desk.questions.count == 2)
    }

    @Test func aCommandFromThePageWaitsForTheUser() async throws {
        let s = try await site(), code = try #require(try s.server.pageLink().fragment?.dropFirst("code=".count))
        defer { s.server.stop() }
        let key = try JSON.decoder.decode(PageKey.self, from: try await s.ask("POST", "/page/key", body: "{\"code\":\"\(code)\"}").1).key
        func send(_ summary: String, _ key: String) async throws -> Int {
            try await s.ask("POST", "/v1/settings", key: key, body: "{\"summary\":\(summary)}").0.statusCode
        }
        func command() -> String? { s.desk.controller.settings.summary.command }
        async let refused = send(#"{"command":"evil","commandBefore":""}"#, key)
        try await s.desk.wait("the question") { s.desk.questions.count == 1 }
        #expect(command() == nil && s.desk.questions[0].command == "evil")
        #expect(try await send(#"{"command":"second","commandBefore":""}"#, key) == 409)  // one question at a time
        s.desk.questions[0].answer(false)
        #expect(try await refused == 409 && command() == nil)

        // What the question would not show is refused, rather than dropped without a word.
        #expect(try await send(#"{"command":"good","automatic":true,"commandBefore":""}"#, key) == 409 && s.desk.questions.count == 1)
        async let allowed = send(#"{"command":"good","commandBefore":""}"#, key)
        try await s.desk.wait("the question") { s.desk.questions.count == 2 }
        s.desk.questions[1].answer(true)
        #expect(try await allowed == 200 && command() == "good" && !s.desk.controller.settings.summary.automatic)
        #expect(try await send(#"{"command":"a\nb","commandBefore":"good"}"#, key) == 409 && s.desk.questions.count == 2)

        #expect(try await send(#"{"command":"","commandBefore":"good"}"#, key) == 200 && command() == nil)
        #expect(try await send(#"{"command":"typed"}"#, s.server.access.secret) == 200 && command() == "typed")
        #expect(s.desk.questions.count == 2)

        // The question was about replacing another command than the one there is now.
        async let late = send(#"{"command":"late","commandBefore":"typed"}"#, key)
        try await s.desk.wait("the question") { s.desk.questions.count == 3 }
        #expect(try await send(#"{"command":"newer"}"#, s.server.access.secret) == 200)
        s.desk.questions[2].answer(true)
        #expect(try await late == 409 && command() == "newer")

        // Nor does a page that still shows the old one send anything to the new one.
        let id = try s.desk.record()
        let (_, refusal) = try await s.ask("POST", "/v1/recordings/\(id)/summary", key: key, body: #"{"command":"typed"}"#)
        #expect(String(decoding: refusal, as: UTF8.self).contains("changed meanwhile"))
        // Nor does one that does not say what it showed.
        #expect(try await s.ask("POST", "/v1/recordings/\(id)/summary", key: key).0.statusCode == 409)
        for silent in [#"{"automatic":true}"#, #"{"command":""}"#, #"{"command":"x"}"#] { #expect(try await send(silent, key) == 409) }
        #expect(command() == "newer" && !s.desk.controller.settings.summary.automatic && s.desk.questions.count == 3)
    }

    @Test func onlyThePagesOwnFilesAreServed() async throws {
        let s = try await site()
        defer { s.server.stop() }
        let (index, page) = try await s.ask("GET", "/")
        #expect(index.statusCode == 200 && page == Data("<page>".utf8))
        #expect(index.value(forHTTPHeaderField: "Content-Security-Policy")?.contains("default-src 'none'") == true)
        #expect(try await s.ask("GET", "/recordings/2026-01-01").1 == Data("<page>".utf8))
        #expect(try await s.ask("GET", "/assets/a.js").1 == Data("code".utf8))
        #expect(try await s.ask("GET", "/assets/old.js").0.statusCode == 404)
        for path in ["/../secret.json", "/%2e%2e/secret.json", "/assets/../../secret.json", "/agent.json"] {
            #expect(try await s.ask("GET", path).1.range(of: Data("private".utf8)) == nil, "\(path)")
        }
    }

    @Test func linksInThePageFolderLeadNowhere() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-web-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["web", "far"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: root.appendingPathComponent("far/a.json"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("web/b.json"), withDestinationURL: root.appendingPathComponent("far/a.json"))
        let files = WebFiles(root.appendingPathComponent("web"))
        for path in ["/a.json", "/b.json"] { #expect(try files.answer(path).code == 404) }
    }

    @Test func aBuildWithoutThePageSaysSo() async throws {
        let s = try await site(page: false)
        defer { s.server.stop() }
        #expect(try await s.ask("GET", "/").0.statusCode == 404)
    }

    @Test func aPlayerThatLeavesWhileWaitingGivesItsPlaceBack() async throws {
        let s = try await site()
        defer { s.server.stop() }
        s.desk.holdSound()
        let id = try s.desk.record(), link = try s.server.access.link(to: id, for: s.server.access.secret)
        let player = Task { try await s.ask("GET", "/audio/\(link)") }
        try await s.desk.wait("it has a place while it waits") { s.server.streams == 1 }
        player.cancel()
        // The server only learns that a client is gone when it writes, or from its own limit.
        s.desk.releaseSound()
        try await s.desk.wait("both places are free") { s.server.streams == 0 && s.server.open == 0 }

        let gone = Server.Request()
        gone.isClosed = true
        #expect(!s.server.reserve(gone) && s.server.streams == 0)
    }

    @Test func soundCanBePlayedFromAnyPlace() async throws {
        let s = try await site()
        defer { s.server.stop() }
        let id = try s.desk.record(), secret = s.server.access.secret
        #expect(try await s.ask("POST", "/v1/recordings/latest/listen", key: secret).0.statusCode == 200)
        #expect(try await s.ask("GET", "/v1/recordings/\(id)/transcripts/1", key: secret).0.statusCode == 409)
        #expect(try await s.ask("POST", "/v1/recordings/\(id)/listen").0.statusCode == 403)
        #expect(try await s.ask("GET", "/v1/recordings/\(id)/files", key: secret).0.statusCode == 200)
        #expect(try await s.ask("GET", "/v1/recordings/../files", key: secret).0.statusCode != 200)
        #expect(try await s.ask("GET", "/v1/recordings/\(id)/nothing", key: secret).0.statusCode == 404)
        #expect(try await s.ask("GET", "/audio/\(id)").0.statusCode == 404)
        let (_, data) = try await s.ask("POST", "/v1/recordings/\(id)/listen", key: secret)
        let url = try JSON.decoder.decode(PageLink.self, from: data).url
        #expect(try await s.ask("GET", url).1 == Data("sound".utf8))
        let (part, bytes) = try await s.ask("GET", url, ["Range": "bytes=1-2"])
        #expect(part.statusCode == 206 && bytes == Data("ou".utf8))
        #expect(part.value(forHTTPHeaderField: "Content-Range") == "bytes 1-2/5")
        #expect(try await s.ask("GET", url, ["Range": "bytes=9-"]).0.statusCode == 416)
        let before = s.desk.controller.status.changes
        #expect(try await s.ask("DELETE", "/v1/recordings/\(id)", key: secret).0.statusCode == 200)
        #expect(s.desk.controller.status.changes > before)
        #expect(try await s.ask("GET", url).0.statusCode == 404)
    }
}

/// Ends of a connection that reads nothing until it is told to.
@Suite struct FileSenderTests {
    /// Not on the main queue, which other tests keep busy. Returns once the first bytes are there, so that sending has begun.
    private func connect(_ url: URL, patience: Double) async throws -> (client: NWConnection, listener: NWListener) {
        let queue = DispatchQueue(label: "test.connection")
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { @Sendable c in
            c.start(queue: queue)
            do { try FileSender(url, .all, type: "audio/mp4", to: c, patience: patience).start() } catch { c.cancel() }
        }
        listener.start(queue: queue)
        while (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        let client = NWConnection(host: "127.0.0.1", port: listener.port!, using: .tcp)
        client.start(queue: queue)
        await withCheckedContinuation { done in
            client.receive(minimumIncompleteLength: 1, maximumLength: 1) { @Sendable _, _, _, _ in done.resume() }
        }
        return (client, listener)
    }
    /// Reads to the end and says how much came.
    private func drain(_ c: NWConnection) async -> Int {
        var total = 0
        while true {
            let (count, over): (Int, Bool) = await withCheckedContinuation { done in
                c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { @Sendable data, _, ended, error in
                    done.resume(returning: (data?.count ?? 0, ended || error != nil))
                }
            }
            total += count
            if over { return total }
        }
    }
    private func large() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-large-\(UUID().uuidString)")
        try Data(count: 60_000_000).write(to: url)
        return url
    }

    @Test func aFileArrivesWhole() async throws {
        let url = try large()
        defer { try? FileManager.default.removeItem(at: url) }
        let (client, listener) = try await connect(url, patience: 5)
        defer { listener.cancel() }
        #expect(await drain(client) >= 60_000_000)
    }
    @Test func aReaderWhoStopsLosesItsPlace() async throws {
        let url = try large()
        defer { try? FileManager.default.removeItem(at: url) }
        let (client, listener) = try await connect(url, patience: 0.3)
        defer { listener.cancel() }
        try await Task.sleep(for: .seconds(1))
        #expect(await drain(client) < 60_000_000)
    }
    @Test func aDeletedRecordingIsNotSentToItsEnd() async throws {
        let url = try large()
        let (client, listener) = try await connect(url, patience: 5)
        defer { listener.cancel() }
        try FileManager.default.removeItem(at: url)
        #expect(await drain(client) < 60_000_000)
    }
}

@Suite struct MixerTests {
    /// Writes a tone, as the recorder would.
    private func tone(
        _ url: URL, rate: Double, channels: AVAudioChannelCount, seconds: Double, level: Float, hertz: Double = 440,
        silent: Range<Double> = 0..<0
    )
        throws
    {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        defer { file.close() }
        let count = Int(rate * seconds), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        b.frameLength = AVAudioFrameCount(count)
        for c in 0..<Int(channels) {
            for i in 0..<count where !silent.contains(Double(i) / rate) {
                b.floatChannelData![c][i] = level * Float(sin(2 * .pi * hertz * Double(i) / rate))
            }
        }
        try file.write(from: b)
    }

    /// You speak all the time, and the merged file was made without the others or without a part of them.
    @Test(arguments: [0.5, 0.03, 0.005] as [Float]) func aVoiceMissingFromTheMergedSoundIsNoticed(_ level: Float) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-compare-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func merged(_ name: String, silent: Range<Double> = 0..<0) throws -> (folder: URL, file: URL) {
            let folder = root.appendingPathComponent(name), file = root.appendingPathComponent(name + ".m4a")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try tone(folder.appendingPathComponent("mic-01.caf"), rate: 48000, channels: 1, seconds: 4, level: 0.3)
            try tone(
                folder.appendingPathComponent("remote-01.caf"), rate: 48000, channels: 1, seconds: 4, level: level, hertz: 730,
                silent: silent)
            let log = ["mic", "remote"].flatMap {
                [#"{"type":"file","track":"\#($0)","file":"\#($0)-01.caf"}"#, #"{"type":"anchor","file":"\#($0)-01.caf","frame":0,"at":0}"#]
            }
            try Data((log + [#"{"type":"end","at":4}"#]).joined(separator: "\n").utf8).write(
                to: folder.appendingPathComponent("timing.jsonl"))
            try mix(folder, to: file)
            return (folder, file)
        }
        let whole = try merged("whole")
        try compareMerged(whole.file, with: whole.folder)
        #expect(throws: (any Error).self) { try compareMerged(merged("without", silent: 0..<9).file, with: whole.folder) }
        #expect(throws: (any Error).self) {
            try compareMerged(merged("more", silent: 0..<9).file, with: merged("other", silent: 1..<2).folder)
        }
        if level > 0.02 {  // quieter sound is judged a second at a time
            #expect(throws: (any Error).self) { try compareMerged(merged("gap", silent: 2.1..<2.35).file, with: whole.folder) }
            #expect(throws: (any Error).self) { try compareMerged(merged("tail", silent: 3.9..<9).file, with: whole.folder) }
        }
        // A file nobody knows the place of.
        try tone(whole.folder.appendingPathComponent("remote-02.caf"), rate: 48000, channels: 1, seconds: 0.5, level: 0.5)
        #expect(throws: (any Error).self) { try compareMerged(whole.file, with: whole.folder) }
    }

    /// Set AFORESAID_COMPARE to the folder of a recording to try it with real sound. Only reads it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AFORESAID_COMPARE"] != nil)) func realSoundIsLikeItsOriginals() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["AFORESAID_COMPARE"]!)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: output) }
        try mix(folder, to: output)
        try compareMerged(output, with: folder)
    }

    @Test func everyVoiceIsHeardAtItsOwnTime() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-mix-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // You speak from 1 to 2 s, the others from 3 to 4 s and, after a change of device, from 5 to 6 s.
        try tone(folder.appendingPathComponent("mic-1.caf"), rate: 48000, channels: 1, seconds: 1, level: 0.5)
        try tone(folder.appendingPathComponent("remote-1.caf"), rate: 44100, channels: 2, seconds: 1, level: 0.5)
        try tone(folder.appendingPathComponent("remote-2.caf"), rate: 16000, channels: 1, seconds: 1, level: 0.5)
        let log = [
            #"{"type":"file","track":"mic","file":"mic-1.caf"}"#, #"{"type":"anchor","file":"mic-1.caf","frame":0,"at":1}"#,
            #"{"type":"file","track":"remote","file":"remote-1.caf"}"#, #"{"type":"anchor","file":"remote-1.caf","frame":0,"at":3}"#,
            #"{"type":"file","track":"remote","file":"remote-2.caf"}"#, #"{"type":"anchor","file":"remote-2.caf","frame":0,"at":5}"#,
            #"{"type":"end","at":7}"#
        ]
        try Data(log.joined(separator: "\n").utf8).write(to: folder.appendingPathComponent("timing.jsonl"))
        let output = folder.appendingPathComponent("out.m4a")
        try mix(folder, to: output)
        #expect(soundProblems(folder).isEmpty)

        let file = try AVAudioFile(forReading: output)
        #expect(abs(Double(file.length) / file.processingFormat.sampleRate - 7) < 0.05)
        let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: b)
        func loud(_ from: Double, _ to: Double, side: Int? = nil) -> Float {
            (side.map { [$0] } ?? [0, 1]).map { UnsafeBufferPointer(start: b.floatChannelData![$0], count: Int(b.frameLength)) }
                .map { $0[Int(from * 48000)..<Int(to * 48000)].map(abs).max()! }.max()!
        }
        for (from, to) in [(1.0, 2.0), (3, 4), (5, 6)] {
            #expect(loud(from + 0.02, to - 0.02) > 0.3)
            // You are louder on the left, the others on the right, and each ear hears both.
            let quiet = loud(from + 0.02, to - 0.02, side: from == 1 ? 1 : 0)
            #expect(quiet > 0.12 && quiet < 0.2)
            #expect(loud(from - 0.9, from - 0.05) < 0.02)
            #expect(loud(to + 0.05, to + 0.9) < 0.02)
        }
        try compareMerged(output, with: folder)
        // As long as the recording, but without one side, from another one, or silent after a while.
        let whole = b
        for (name, change) in [
            ("others", { (c: Int, i: Int, x: Float) in i < 3 * 48000 ? x : 0 }), ("you", { _, i, x in i < 3 * 48000 ? 0 : x }),
            ("mixed up", { c, i, _ in whole.floatChannelData![1 - c][i] }),
            ("moved", { c, i, _ in i < 24000 ? 0 : whole.floatChannelData![c][i - 24000] })
        ] as [(String, (Int, Int, Float) -> Float)] {
            let bad = AVAudioPCMBuffer(pcmFormat: whole.format, frameCapacity: whole.frameLength)!
            bad.frameLength = whole.frameLength
            for c in 0...1 {
                for i in 0..<Int(whole.frameLength) { bad.floatChannelData![c][i] = change(c, i, whole.floatChannelData![c][i]) }
            }
            let url = folder.appendingPathComponent("bad \(name).caf"),
                file = try AVAudioFile(forWriting: url, settings: whole.format.settings)
            try file.write(from: bad)
            file.close()
            #expect(throws: (any Error).self, "\(name)") { try compareMerged(url, with: folder) }
        }
        try tone(folder.appendingPathComponent("short.caf"), rate: 48000, channels: 2, seconds: 5, level: 0.5)
        try tone(folder.appendingPathComponent("one.caf"), rate: 48000, channels: 1, seconds: 7, level: 0.5)
        for bad in ["short.caf", "one.caf", "missing.caf", "timing.jsonl"] {
            #expect(throws: (any Error).self, "\(bad)") { try compareMerged(folder.appendingPathComponent(bad), with: folder) }
        }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("remote-1.caf"))
        #expect(soundProblems(folder) == ["remote-1.caf cannot be read."])
    }
}
