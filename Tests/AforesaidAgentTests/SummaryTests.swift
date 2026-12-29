import AforesaidCore
import Foundation
import Testing

@testable import AforesaidAgent

@MainActor @Suite struct SummaryTests {
    private func transcribed(_ d: Desk) async throws -> String {
        let id = try d.record()
        try d.engines.last!.succeed()
        try await d.wait("published") { d.state(id) == .done }
        return id
    }
    private func on(_ d: Desk, automatic: Bool = false) throws {
        try d.controller.setPreferences(.init(summary: .init(command: "writer -p", automatic: automatic, instructions: "In Russian.")))
    }

    @Test func isWrittenWhenAskedAndKeptBesideTheTranscript() async throws {
        let d = try Desk(), id = try await transcribed(d), s: Summaries = d.controller.summaries
        #expect(throws: (any Error).self) { try s.add(id) }  // no command is set, so nothing goes anywhere
        try on(d)
        d.pass(3)
        #expect(d.commands.isEmpty)
        try s.add(id)
        try await d.wait("begun") { d.commands.count == 1 }
        let run = d.commands[0]
        #expect(run.input.contains("Hello.") && run.input.contains("In Russian.") && run.input.contains("**You**"))
        #expect(try d.store.summary(id)?.state == .queued)
        run.done(.success("Everybody said hello [0:00:00]."))
        let got = try #require(try d.store.summary(id))
        #expect(got.state == .done && got.revision == 1 && got.madeBy == "writer")
        #expect(try String(contentsOf: d.store.folder(id).appendingPathComponent("summary.md"), encoding: .utf8).contains("said hello"))

        // A failure keeps what is there, and is not tried again by itself.
        try s.add(id)
        try await d.wait("begun") { d.commands.count == 2 }
        d.commands[1].done(.failure(StorageError("No more credits.")))
        d.pass(5)
        let failed = try #require(try d.store.summary(id))
        #expect(failed.state == .failed && failed.problem == "No more credits." && failed.text == got.text && d.commands.count == 2)

        try s.keep("My own words.", for: id)
        #expect(try d.store.summary(id)?.madeBy == "you" && d.store.summary(id)?.text == "My own words.")
    }

    @Test func namesTheRecordingUntilTheUserDoes() async throws {
        let d = try Desk(), id = try await transcribed(d), s: Summaries = d.controller.summaries
        func write(_ answer: String, meanwhile: () throws -> Void = {}) async throws {
            let n = d.commands.count + 1
            try s.add(id)
            try await d.wait("begun") { d.commands.count == n }
            try meanwhile()
            d.commands[n - 1].done(.success(answer))
        }
        func title() throws -> String { try d.store.find(id).title }
        let first = try title()
        try on(d)
        try await write("Aforesaid-Title: Plan\n\nHello.")  // nobody asked for one, so it is text
        #expect(try title() == first && d.store.summary(id)?.text?.hasPrefix("Aforesaid-Title") == true)

        try d.controller.setPreferences(.init(summary: .init(title: true)))
        try await write("Aforesaid-Title: Plan\n\nHello.")
        #expect(try title() == "Plan" && d.store.find(id).titleFrom == .summary && d.store.summary(id)?.text == "Hello.")
        #expect(d.told.last == "Summary ready" && !d.toldMore.contains { $0.contains("Plan") })
        #expect(throws: (any Error).self) { try d.controller.change(id, .init(title: "Old", titleBefore: "Old")) }  // from an old page
        #expect(try d.store.find(id).titleFrom == .summary)
        try await write("Aforesaid-Title: Better plan\n\nHello.")
        #expect(try title() == "Better plan")
        try await write("Aforesaid-Title: Only this")
        #expect(try title() == "Better plan" && d.store.summary(id)?.state == .failed && d.store.summary(id)?.text == "Hello.")

        try await write("Aforesaid-Title: Too late\n\nHello again.") { _ = try d.controller.change(id, .init(title: "Mine")) }
        #expect(try title() == "Mine" && d.store.summary(id)?.text == "Hello again.")
        try await write("Hello.")
        #expect(d.commands.last?.input.contains("Aforesaid-Title") == false && d.commands.last?.input.contains("Title: Mine") == true)
        try s.keep("Aforesaid-Title: Plan\n\nBy hand.", for: id)
        #expect(try title() == "Mine" && d.store.summary(id)?.text?.hasPrefix("Aforesaid-Title") == true)
    }

    @Test func automaticOnesWaitForTheCallAndDoNotReplaceAnything() async throws {
        let d = try Desk()
        try on(d, automatic: true)
        let id = try d.record()
        try d.engines.last!.write()
        d.engines.last!.say(.init(written: true))
        let call = try d.controller.start()
        d.engines.last!.end(3)
        try await d.wait("published") { d.state(id) == .done }
        d.pass(3)
        #expect(try d.store.summary(id)?.state == .queued && d.commands.isEmpty)
        d.controller.stop(call.id)
        d.recorders.last!.finish()
        d.pass(1)
        try await d.wait("begun") { d.commands.count == 1 }
        d.commands[0].done(.success("Short."))
        d.controller.summaries.transcribed(id)
        #expect(try d.store.summary(id)?.state == .done)
    }

    @Test func goesOnAfterARestartButNotForEver() async throws {
        let d = try Desk(), id = try await transcribed(d)
        try on(d)
        try d.controller.summaries.add(id)
        for n in 1...2 {
            try await d.wait("begun") { d.commands.count == n }
            try d.restart()
            d.pass(1)
        }
        #expect(try d.store.summary(id)?.state == .failed && d.commands.count == 2)
    }

    @Test func nobodyGetsATextThatWasMeantForSomebodyElse() async throws {
        let d = try Desk()
        try on(d, automatic: true)
        let id = try d.record()
        try d.engines.last!.write()
        d.engines.last!.say(.init(written: true))
        let call = try d.controller.start()  // so that it waits
        d.engines.last!.end(3)
        try await d.wait("queued") { (try? d.store.summary(id))?.state == .queued }
        // Another program is chosen before it is its turn.
        try d.controller.setPreferences(.init(summary: .init(command: "other")))
        d.controller.stop(call.id)
        d.recorders.last!.finish()
        d.pass(2)
        #expect(try d.commands.isEmpty && d.store.summary(id)?.problem?.contains("changed") == true)
        try d.controller.setPreferences(.init(summary: .init(command: "a")))
        let next = try d.controller.start()
        try d.controller.summaries.add(id)
        try d.controller.setPreferences(.init(summary: .init(command: "b")))
        try await d.wait("given up") { (try? d.store.summary(id))?.state == .failed }
        #expect(try d.commands.isEmpty && d.store.summary(id)?.receiver?.contains("command ") == true)
        d.controller.stop(next.id, discard: true)
        d.recorders.last!.finish()
        try d.controller.setPreferences(.init(summary: .init(command: "other")))
        // Asked for again, it goes there.
        try d.controller.summaries.add(id)
        try await d.wait("begun") { d.commands.count == 1 }
        // Changed while the transcript was being read.
        try d.controller.summaries.cancel(id)
        try d.controller.summaries.add(id)  // nothing has gone out yet in this very moment
        try d.controller.setPreferences(.init(summary: .init(command: "writer -p")))
        try await d.wait("given up") { (try? d.store.summary(id))?.state == .failed }
        #expect(d.commands.count == 1)
    }

    @Test func canBeCancelledAndEndsWithItsRecording() async throws {
        let d = try Desk(), id = try await transcribed(d), s: Summaries = d.controller.summaries
        try on(d)
        try s.add(id)
        try await d.wait("begun") { d.commands.count == 1 }
        try s.cancel(id)
        #expect(try d.commands[0].killed && d.store.summary(id)?.state == .failed)
        try s.add(id)
        try await d.wait("begun again") { d.commands.count == 2 }
        d.pass(Int(Summaries.patience) + 2)
        #expect(try d.commands[1].killed && d.store.summary(id)?.problem?.contains("15 minutes") == true)
        try s.add(id)
        try await d.wait("begun again") { d.commands.count == 3 }
        var isGone = false
        d.controller.delete(id) { _ in isGone = true }
        try await d.wait("deleted") { isGone }
        d.commands[2].done(.success("Too late."))
        #expect(d.commands[2].killed && !FileManager.default.fileExists(atPath: d.store.folder(id).path))
    }

    /// The real thing, with small programs.
    @Test func aProgramReadsWritesAndIsStopped() async throws {
        func run(_ command: String, _ input: String = "x") async -> Result<String, any Error> {
            var s = SummarySettings()
            s.command = command
            return await withCheckedContinuation { c in
                do { _ = try CommandRun.launch(s, input) { c.resume(returning: $0) } } catch { c.resume(returning: .failure(error)) }
            }
        }
        // Longer than a pipe holds, in both directions.
        let long = String(repeating: "Привет. ", count: 40_000)
        #expect(try await run("cat", long).get() == long.trimmingCharacters(in: .whitespaces))
        #expect(try await run("ls -A; echo here").get() == "here")
        await #expect(throws: StorageError("It ended without a summary.")) { try await run("true", long).get() }
        await #expect(throws: StorageError("No more credits.")) {
            try await run("echo first >&2; echo 'No more credits.' >&2; exit 1").get()
        }
        await #expect(throws: StorageError("It wrote far more than a summary.")) { try await run("yes").get() }

        // Something that stays in the background does not hold it up.
        #expect(try await run("sleep 31.4159 & echo done").get() == "done")
        // And ends with it.
        let look = Process()
        look.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        look.arguments = ["-f", "sleep 31.4159"]
        look.standardOutput = FileHandle.nullDevice
        try await Task.sleep(for: .milliseconds(200))
        try look.run()
        look.waitUntilExit()
        #expect(look.terminationStatus == 1)
        await #expect(throws: StorageError("It ended before it had read the whole transcript.")) {
            try await run("head -c 5", long).get()
        }
    }
}
