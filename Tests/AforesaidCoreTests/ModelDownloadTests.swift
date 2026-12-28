import Foundation
import Network
import Synchronization
import Testing

@testable import AforesaidCore

/// Against a small server on this computer.
@Suite struct ModelDownloadTests {
    private func fetch(_ answer: Data, bytes: Int, endless: Bool = false, _ sent: @escaping @Sendable (Int) -> Void = { _ in }) async throws
        -> String
    {
        let listener = try NWListener(using: .tcp, on: .any)
        defer { listener.cancel() }
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 10000) { _, _, _, _ in
                @Sendable func send(_ data: Data, _ left: Int = 500) {
                    sent((500 - left) * data.count)
                    c.send(
                        content: data,
                        completion: .contentProcessed { error in endless && error == nil && left > 0 ? send(data, left - 1) : c.cancel() })
                }
                c.send(content: answer, completion: .contentProcessed { _ in endless ? send(Data(count: 100_000)) : c.cancel() })
            }
        }
        listener.start(queue: .global())
        for _ in 0..<500 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let port = try #require(listener.port?.rawValue)
        let file = try await ModelDownload.fetch(URL(string: "http://127.0.0.1:\(port)/model.bin")!, bytes: bytes) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        return try String(contentsOf: file, encoding: .utf8)
    }
    private func page(_ text: String, status: String = "200 OK", length: Bool = true) -> Data {
        Data("HTTP/1.1 \(status)\r\n\(length ? "Content-Length: \(text.utf8.count)\r\n" : "")Connection: close\r\n\r\n\(text)".utf8)
    }

    @Test func aFileOfTheRightSizeArrives() async throws { #expect(try await fetch(page("model"), bytes: 5) == "model") }

    @Test(arguments: [
        ("<html>Sign in</html>", "200 OK", true, "something else"),
        (String(repeating: "x", count: 3_000_000), "200 OK", true, "something else"),
        (String(repeating: "x", count: 3_000_000), "200 OK", false, "something else"), ("no", "403 Forbidden", true, "without a login"),
        ("no", "404 Not Found", true, "does not have")
    ]) func anythingElseIsNamed(text: String, status: String, length: Bool, says: String) async throws {
        do {
            _ = try await fetch(page(text, status: status, length: length), bytes: 1000)
            Issue.record("It was taken")
        } catch { #expect(error.localizedDescription.contains(says), "\(error.localizedDescription)") }
    }

    /// The server gives up after 50 MB, so that a failure here does not fill the disk.
    @Test func aServerThatNeverStopsIsStopped() async throws {
        let most = Mutex(0)
        await #expect(throws: StorageError.self) {
            try await fetch(page("", length: false), bytes: 1000, endless: true) { n in most.withLock { $0 = max($0, n) } }
        }
        #expect(most.withLock { $0 } < 20_000_000)
    }

    @Test func aCompressedAnswerCountsAsWhatIsInIt() async throws {
        let body = Data([
            0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff, 0xcb, 0xcd, 0x4f, 0x49, 0xcd, 0xc9, 0x1d, 0x25, 0x46, 0x89, 0x51,
            0x62, 0x94, 0x18, 0x25, 0x46, 0x89, 0x51, 0x62, 0x28, 0x13, 0x00, 0x33, 0x7f, 0x2d, 0x91, 0xd0, 0x07, 0x00, 0x00
        ])
        let head = "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        #expect(try await fetch(Data(head.utf8) + body, bytes: 2000) == String(repeating: "model", count: 400))
    }

    @Test func theWayStaysEncrypted() {
        let from = URL(string: "https://a.example/x")
        #expect(ModelDownload.mayFollow(from: from, to: URL(string: "https://b.example/x")))
        #expect(!ModelDownload.mayFollow(from: from, to: URL(string: "http://a.example/x")))
    }
}
