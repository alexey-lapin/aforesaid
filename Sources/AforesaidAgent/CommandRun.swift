import AforesaidCore
import Foundation

/// What a program printed, or why there is nothing.
typealias CommandLaunch =
    @MainActor (SummarySettings, _ input: String, @escaping @MainActor (Result<String, any Error>) -> Void) throws -> any CommandRunning

@MainActor
protocol CommandRunning: AnyObject {
    /// Nothing is reported afterwards.
    func kill()
}

/// One run of a program that reads a text and prints another. It works in an empty folder of its own, which is deleted afterwards, and gets
/// none of this app's environment.
@MainActor
final class CommandRun: CommandRunning {
    static let mostOutput = 1_000_000

    private let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    private let folder: URL
    private var done: (@MainActor (Result<String, any Error>) -> Void)?
    private var printed = Data(), complaints = Data()
    private var open = 4  // the input, both outputs and the program itself
    private var hasReadAll = false, isFinished = false

    static func launch(
        _ settings: SummarySettings, _ input: String, _ done: @escaping @MainActor (Result<String, any Error>) -> Void
    ) throws -> any CommandRunning {
        let path = SummaryTool.folders()
        if settings.tool == "command", let command = settings.command {
            return try CommandRun(URL(fileURLWithPath: "/bin/zsh"), ["-lc", command], ["PATH": path.joined(separator: ":")], input, done)
        }
        guard let tool = SummaryTool.all.first(where: { $0.id == settings.tool }) else {
            throw StorageError("No program for summaries is chosen.")
        }
        guard let program = tool.find(in: path) else { throw StorageError("\(tool.name) was not found on this Mac.") }
        let environment = tool.environment.merging(["PATH": path.joined(separator: ":")]) { a, _ in a }
        return try CommandRun(program, tool.arguments, environment, input, done)
    }

    init(
        _ program: URL, _ arguments: [String], _ environment: [String: String], _ text: String,
        _ done: @escaping @MainActor (Result<String, any Error>) -> Void
    ) throws {
        self.done = done
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-\(UUID().uuidString)")
        // Otherwise writing to a program that has already ended would end this one too.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw StorageError("The connection to it could not be prepared.")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment.merging(
            ["HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]) { a, _ in a }
        process.currentDirectoryURL = folder
        process.qualityOfService = .utility
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // These handlers keep this object alive until the program has ended.
        read(output) { $0.printed.append($1) }
        read(errors) { $0.complaints = ($0.complaints + $1).suffix(4000) }
        process.terminationHandler = { @Sendable _ in
            DispatchQueue.main.async {
                self.closed()
                // Something it started can hold the output open. That is not waited for: the program itself says that it is done.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard self.open > 0 else { return }
                    self.signal(SIGKILL)  // its group still exists, so the number belongs to nobody else
                    self.finish()
                }
            }
        }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        // A long text does not fit into the pipe at once, so this waits for the program to read it. If it does not, it says itself why.
        DispatchQueue.global(qos: .utility).async { [handle = input.fileHandleForWriting] in
            let done: Void? = attempt(Log.summaries, "Handing over a text") {
                try handle.write(contentsOf: Data(text.utf8))
                try handle.close()
            }
            DispatchQueue.main.async {
                self.hasReadAll = done != nil
                self.closed()
            }
        }
    }

    private func read(_ pipe: Pipe, _ add: @escaping @MainActor (CommandRun, Data) -> Void) {
        pipe.fileHandleForReading.readabilityHandler = { @Sendable handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                if data.isEmpty { return self.closed() }
                guard self.done != nil else { return }
                add(self, data)
                if self.printed.count > Self.mostOutput { self.end(.failure(StorageError("It wrote far more than a summary."))) }
            }
        }
    }

    func kill() {
        done = nil
        stop()
    }

    /// Asks first. macOS gives the program a group of its own, so this also reaches what it has started.
    private func stop() {
        guard process.isRunning else { return }
        signal(SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if self.process.isRunning { self.signal(SIGKILL) } }
    }
    private func signal(_ signal: Int32) {
        if process.processIdentifier > 1 { Darwin.kill(-process.processIdentifier, signal) }
    }

    private func closed() {
        open -= 1
        if open == 0 { finish() }
    }

    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        try? FileManager.default.removeItem(at: folder)
        let text = String(decoding: printed, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == 0, !text.isEmpty {
            // Otherwise a summary of the first half would look like one of everything.
            return end(hasReadAll ? .success(text) : .failure(StorageError("It ended before it had read the whole transcript.")))
        }
        // Programs say last what went wrong.
        let last = String(decoding: complaints, as: UTF8.self).split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }
        end(.failure(StorageError(last.map { String($0.prefix(300)) } ?? "It ended without a summary.")))
    }

    private func end(_ result: Result<String, any Error>) {
        let done = done
        self.done = nil
        stop()
        done?(result)
    }
}
