import AforesaidCore
import Foundation
import Network

/// What the server sends back.
struct Answer {
    enum Content {
        case data(Data)
        case file(URL, ByteRange)
    }
    var code: Int
    var type: String
    var content: Content

    static func json(_ code: Int, _ value: some Encodable) throws -> Answer {
        Answer(code: code, type: "application/json", content: .data(try JSON.encoder.encode(value)))
    }

    static func head(_ code: Int, _ type: String, _ length: Int?, _ more: [String] = []) -> Data {
        let names = [200: "OK", 206: "Partial Content", 416: "Range Not Satisfiable"]
        let lines =
            [
                "HTTP/1.1 \(code) \(names[code] ?? "Error")", "Content-Type: \(type)", "Connection: close",
                "Cache-Control: no-store", "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer",
                "Cross-Origin-Resource-Policy: same-origin",
                // The page may load nothing from anywhere else, and no other page may show it.
                "Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; "
                    + "font-src 'self'; connect-src 'self'; media-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
            ] + (length.map { ["Content-Length: \($0)"] } ?? []) + more
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }
}

/// Sends a file in small parts, each after the browser has taken the one before. On a queue of its own, because disks can be
/// slow.
actor FileSender {
    private nonisolated let queue = DispatchSerialQueue(label: "aforesaid.file", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let connection: NWConnection
    private let handle: FileHandle
    private let head: Data
    private var left: Int
    private var sent = 0
    private let patience: Double

    init(_ url: URL, _ range: ByteRange, type: String, to connection: NWConnection, patience: Double = 300) throws {
        self.patience = patience
        self.connection = connection
        handle = try FileHandle(forReadingFrom: url)
        let size = Int(try handle.seekToEnd())
        switch range {
        case .all:
            left = size
            head = Answer.head(200, type, size, ["Accept-Ranges: bytes"])
            try handle.seek(toOffset: 0)
        case .part(let part):
            guard part.upperBound <= size else { throw APIError("The file has changed.") }
            left = part.count
            head = Answer.head(
                206, type, part.count, ["Accept-Ranges: bytes", "Content-Range: bytes \(part.lowerBound)-\(part.upperBound - 1)/\(size)"])
            try handle.seek(toOffset: UInt64(part.lowerBound))
        case .impossible:
            left = 0
            head = Answer.head(416, type, 0, ["Content-Range: bytes */\(size)"])
        }
    }

    nonisolated func start() { queue.async { self.assumeIsolated { $0.send($0.head) } } }

    private func send(_ data: Data) {
        sent += 1
        // A player that stopped reading gives up its place. It asks for the rest when it goes on.
        queue.asyncAfter(deadline: .now() + patience) { [weak self, sent] in
            self?.assumeIsolated { if $0.sent == sent { $0.connection.cancel() } }
        }
        connection.send(
            content: data,
            completion: .contentProcessed { @Sendable [self] error in
                queue.async { self.assumeIsolated { $0.next(failed: error != nil) } }
            })
    }

    private func next(failed: Bool) {
        // A deleted recording is not sent to its end.
        var file = stat()
        guard !failed, left > 0, fstat(handle.fileDescriptor, &file) == 0, file.st_nlink > 0,
            let data = attempt(Log.server, "Reading a file", { try handle.read(upToCount: min(left, 1 << 18)) }) ?? nil, !data.isEmpty
        else { return connection.cancel() }
        left -= data.count
        send(data)
    }
}
