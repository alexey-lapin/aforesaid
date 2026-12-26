import AforesaidCore
import Foundation

enum EngineEvent: Equatable {
    case message(EngineMessage)
    /// The program has ended and everything it said has arrived. Always the last event.
    case ended(Int32)
}

/// Starts the transcription program. Events arrive later, never during the call.
typealias EngineLaunch = @MainActor (EngineRequest, @escaping @MainActor (EngineEvent) -> Void) throws -> any EngineRun

@MainActor
protocol EngineRun: AnyObject {
    /// Asks it to end, and makes sure of it after three seconds.
    func stop()
    func kill()
    var isRunning: Bool { get }
}

/// One run of `aforesaid-engine`. Knows about pipes and lines, not about recordings.
@MainActor
final class EngineProcess: EngineRun {
    private let process = Process(), input = Pipe(), output = Pipe()
    private let event: @MainActor (EngineEvent) -> Void
    private var buffer = Data()
    private var exit: Int32?
    private var outputEnded = false
    private var ended = false

    static var launcher: EngineLaunch? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/aforesaid-engine")
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return { try EngineProcess(url, $0, $1) }
    }

    init(_ program: URL, _ request: EngineRequest, _ event: @escaping @MainActor (EngineEvent) -> Void) throws {
        self.event = event
        process.executableURL = program
        process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.qualityOfService = .utility
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Otherwise writing to a program that has already ended would end this one too.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw StorageError("The connection to it could not be prepared.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let line = try encoder.encode(request) + Data("\n".utf8)
        // Both handlers keep this object alive until the program has ended.
        output.fileHandleForReading.readabilityHandler = { @Sendable handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { data.isEmpty ? self.closed() : self.receive(data) }
        }
        process.terminationHandler = { @Sendable p in
            let code = p.terminationStatus
            DispatchQueue.main.async { self.exited(code) }
        }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            throw error
        }
        do { try input.fileHandleForWriting.write(contentsOf: line) } catch {
            // Without its request it would wait forever.
            Log.transcripts.error("The request could not be sent: \(Log.kind(error), privacy: .public)")
            stop()
        }
    }

    func stop() {
        attempt(Log.transcripts, "Closing the engine's input") { try input.fileHandleForWriting.close() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.kill() }
    }

    var isRunning: Bool { process.isRunning }
    func kill() { if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) } }

    private func receive(_ data: Data) {
        guard !ended else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[..<end]
            buffer = Data(buffer[(end + 1)...])
            // Libraries may print lines of their own.
            if let m = try? JSONDecoder().decode(EngineMessage.self, from: line) { event(.message(m)) }
        }
    }

    private func closed() {
        outputEnded = true
        finish()
    }

    private func exited(_ code: Int32) {
        exit = code
        finish()
        // The output normally ends with the program. Do not wait forever if it does not.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            self.output.fileHandleForReading.readabilityHandler = nil
            self.closed()
        }
    }

    private func finish() {
        guard let exit, outputEnded, !ended else { return }
        ended = true
        event(.ended(exit))
    }
}
