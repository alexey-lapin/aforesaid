import Foundation
import Network
import Testing

@testable import AforesaidCore

/// Against a small server on this computer.
@Suite struct ModelDownloadTests {
    private func fetch(_ answer: String, bytes: Int) async throws -> String {
        let listener = try NWListener(using: .tcp, on: .any)
        defer { listener.cancel() }
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 10000) { _, _, _, _ in
                c.send(content: Data(answer.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        listener.start(queue: .global())
        for _ in 0..<500 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let port = try #require(listener.port?.rawValue)
        let file = try await ModelDownload.fetch(URL(string: "http://127.0.0.1:\(port)/model.bin")!, bytes: bytes) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        return try String(contentsOf: file, encoding: .utf8)
    }
    private func page(_ text: String, status: String = "200 OK", length: Bool = true) -> String {
        "HTTP/1.1 \(status)\r\n\(length ? "Content-Length: \(text.utf8.count)\r\n" : "")Connection: close\r\n\r\n\(text)"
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

    @Test func theWayStaysEncrypted() {
        let from = URL(string: "https://a.example/x")
        #expect(ModelDownload.mayFollow(from: from, to: URL(string: "https://b.example/x")))
        #expect(!ModelDownload.mayFollow(from: from, to: URL(string: "http://a.example/x")))
    }
}
