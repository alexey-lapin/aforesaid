import AVFoundation
import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@Suite struct PageAccessTests {
    private func request(_ key: String) -> HTTPRequest {
        guard case .request(let r) = HTTPRequest.parse(Data("GET /v1/status HTTP/1.1\r\nAuthorization: Bearer \(key)\r\n\r\n".utf8)) else {
            preconditionFailure()
        }
        return r
    }

    @Test func aCodeWorksOnceAndNotForLong() throws {
        var access = try PageAccess()
        let code = try access.newCode(at: 100)
        #expect(!access.allows(request(code)))
        let key = try access.key(for: code, at: 159)
        #expect(access.allows(request(key)) && access.allows(request(access.secret)) && !access.allows(request("x")))
        #expect(throws: APIError.self) { try access.key(for: code, at: 159) }
        let late = try access.newCode(at: 200)
        #expect(throws: APIError.self) { try access.key(for: late, at: 261) }
        #expect(throws: APIError.self) { try access.key(for: "", at: 200) }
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

    @Test func aBuildWithoutThePageSaysSo() async throws {
        let s = try await site(page: false)
        defer { s.server.stop() }
        #expect(try await s.ask("GET", "/").0.statusCode == 404)
    }

    @Test func soundCanBePlayedFromAnyPlace() async throws {
        let s = try await site()
        defer { s.server.stop() }
        let id = try s.desk.record(), secret = s.server.access.secret
        #expect(try await s.ask("POST", "/v1/recordings/\(id)/listen").0.statusCode == 403)
        #expect(try await s.ask("GET", "/audio/\(id)").0.statusCode == 404)
        let (_, data) = try await s.ask("POST", "/v1/recordings/\(id)/listen", key: secret)
        let url = try JSON.decoder.decode(PageLink.self, from: data).url
        #expect(try await s.ask("GET", url).1 == Data("sound".utf8))
        let (part, bytes) = try await s.ask("GET", url, ["Range": "bytes=1-2"])
        #expect(part.statusCode == 206 && bytes == Data("ou".utf8))
        #expect(part.value(forHTTPHeaderField: "Content-Range") == "bytes 1-2/5")
        #expect(try await s.ask("GET", url, ["Range": "bytes=9-"]).0.statusCode == 416)
        s.desk.controller.delete(id) { _ in }
        try await s.desk.wait("the recording is gone") { (try? s.desk.store.find(id)) == nil }
        #expect(try await s.ask("GET", url).0.statusCode == 409)
    }
}

@Suite struct MixerTests {
    /// Writes a tone, as the recorder would.
    private func tone(_ url: URL, rate: Double, channels: AVAudioChannelCount, seconds: Double, level: Float) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        defer { file.close() }
        let count = Int(rate * seconds), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        b.frameLength = AVAudioFrameCount(count)
        for c in 0..<Int(channels) {
            for i in 0..<count { b.floatChannelData![c][i] = level * Float(sin(2 * .pi * 440 * Double(i) / rate)) }
        }
        try file.write(from: b)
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

        let file = try AVAudioFile(forReading: output)
        #expect(abs(Double(file.length) / file.processingFormat.sampleRate - 7) < 0.05)
        let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: b)
        let samples = UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))
        func loud(_ from: Double, _ to: Double) -> Float { samples[Int(from * 48000)..<Int(to * 48000)].map(abs).max()! }
        for (from, to) in [(1.0, 2.0), (3, 4), (5, 6)] {
            #expect(loud(from + 0.02, to - 0.02) > 0.3)
            #expect(loud(from - 0.9, from - 0.05) < 0.02)
            #expect(loud(to + 0.05, to + 0.9) < 0.02)
        }
    }
}
