import AforesaidCore
import Foundation
import Testing

@Suite struct StorageUseTests {
    @Test func countsModelsSoundAndText() throws {
        let s = Store(root: FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-use-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: s.root) }
        try s.prepare()
        #expect(s.use().models.map(\.state) == [.missing, .missing, .missing, .missing, .missing])
        #expect(
            s.use().models.map(\.fullBytes).reduce(0, +)
                == ModelSet.all.reduce(0) { $0 + $1.bytes })
        for (set, file) in [
            (ModelSet.gigaam, ModelSet.gigaam.files), (.speakers, ModelSet.speakers.files.filter { $0.path.hasSuffix(".mil") })
        ]
        .flatMap({ set, files in files.map { (set, $0) } }) {
            let url = set.place(file, in: s.models)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
            #expect(truncate(url.path, off_t(file.bytes)) == 0)  // the right size, but takes no space
        }
        let m = try s.create(title: "A", app: "a", startedBy: "test", at: Date())
        try Data(count: 1000).write(to: s.folder(m.id).appendingPathComponent("mic-01.caf"))
        try Data(count: 500).write(to: s.folder(m.id).appendingPathComponent(Store.mergedFile))
        let use = s.use()
        #expect(use.models.map(\.state) == [.installed, .incomplete, .missing, .missing, .missing])
        #expect(use.models[0].bytes == use.models[0].fullBytes)
        #expect(use.recordings == 1 && use.soundBytes == 1500 && use.textBytes > 0 && use.freeBytes > 0)
    }
}

@Suite struct DateTests {
    /// A recording is saved many times. Its times must not move.
    @Test func savingAgainDoesNotMoveATime() throws {
        for n in 0..<2000 {
            let first = try JSON.decoder.decode(
                [Date].self, from: JSON.encoder.encode([Date(timeIntervalSince1970: 1_798_000_000 + Double(n) * 0.0137)]))
            let second = try JSON.decoder.decode([Date].self, from: JSON.encoder.encode(first))
            #expect(first == second)
        }
    }
}
