import AVFoundation
import AforesaidCore
import CoreAudio
import Foundation
import Synchronization
import Testing

@testable import AforesaidAgent

/// Passes sound on the way Core Audio does.
private func put(_ ring: SampleRing, _ channels: [[Float]], mixed: Bool = false, at: Double? = 0) {
    let lists = mixed ? [(0..<channels[0].count).flatMap { i in channels.map { $0[i] } }] : channels
    let list = AudioBufferList.allocate(maximumBuffers: lists.count)
    for (i, samples) in lists.enumerated() {
        let data = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        data.initialize(from: samples, count: samples.count)
        list[i] = AudioBuffer(mNumberChannels: mixed ? UInt32(channels.count) : 1, mDataByteSize: UInt32(samples.count * 4), mData: data)
    }
    ring.put(list.unsafePointer, at: at)
    for b in list { b.mData?.deallocate() }
    free(list.unsafeMutablePointer)
}

@Suite struct SampleRingTests {
    @Test func mixesAPairButTakesTheFirstOfMany() {
        let ring = SampleRing(frames: 100, buffers: 10)
        put(ring, [[1, 0], [0, 0.5]], at: 1)
        put(ring, [[1, 0], [0, 0.5]], mixed: true, at: 2)
        put(ring, [[1, 2], [9, 9], [9, 9]], mixed: true, at: 3)
        #expect(ring.take()?.samples == [0.5, 0.25])
        #expect(ring.take()?.samples == [0.5, 0.25])
        let third = ring.take()
        #expect(third?.at == 3 && third?.samples == [1, 2])
        #expect(ring.take() == nil && ring.lost == 0)
    }

    @Test func keepsTheOrderAcrossTheEnd() {
        let ring = SampleRing(frames: 7, buffers: 3)
        for n in 0..<20 {
            put(ring, [[Float](repeating: Float(n), count: 5)], at: Double(n))
            let next = ring.take()
            #expect(next?.at == Double(n) && next?.samples == [Float](repeating: Float(n), count: 5))
        }
        #expect(ring.lost == 0)
    }

    @Test func dropsNewSoundWhenFull() {
        let ring = SampleRing(frames: 10, buffers: 10)
        for n in 0..<3 { put(ring, [[Float](repeating: Float(n), count: 4)]) }
        put(ring, [[1]], at: nil)
        #expect(ring.lost == 2)
        #expect(ring.take()?.samples.first == 0)
        #expect(ring.take()?.samples.first == 1)
        #expect(ring.take() == nil)
    }

    @Test func eitherLimitCanFillItAndRoomComesBack() {
        let slots = SampleRing(frames: 100, buffers: 2), frames = SampleRing(frames: 6, buffers: 100)
        for ring in [slots, frames] {
            for n in 0..<3 { put(ring, [[Float](repeating: Float(n), count: 3)], at: Double(n)) }
            #expect(ring.waiting == 2 && ring.lost == 1)
            #expect(ring.take()?.at == 0)
            put(ring, [[7, 8, 9]], at: 3)
            #expect(ring.take()?.at == 1)
            #expect(ring.take()?.samples == [7, 8, 9])
            #expect(ring.lost == 1)
        }
    }

    @Test func twoThreadsLoseNothing() async throws {
        let ring = SampleRing(frames: 997, buffers: 64), total = 20_000, deadline = Date() + 20
        @Sendable func piece(_ n: Int) -> [Float] { [Float](repeating: Float(n), count: 1 + n % 40) }
        let producer = Thread {
            var n = 0
            while n < total, Date() < deadline {
                let before = ring.lost
                put(ring, [piece(n)], at: Double(n))
                if ring.lost == before { n += 1 }
            }
        }
        producer.start()
        var next = 0, wrong = 0
        while next < total, Date() < deadline {
            guard let (at, samples) = ring.take() else {
                await Task.yield()
                continue
            }
            if at != Double(next) || samples != piece(next) { wrong += 1 }
            next += 1
        }
        #expect(next == total && wrong == 0)
    }

    /// The rule of the audio thread, checked by listening to the memory allocator on this thread.
    @Test func putNeverAllocates() throws {
        typealias Hook = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger"))
        let hook = symbol.assumingMemoryBound(to: Hook?.self)
        let ring = SampleRing(frames: 48000, buffers: 100)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        for i in 0..<2 {
            list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: calloc(512, 4))
        }
        let pointer = list.unsafePointer, previous = hook.pointee
        allocations.store(0, ordering: .relaxed)
        watched.store(UInt(bitPattern: pthread_self()), ordering: .relaxed)
        hook.pointee = { _, _, _, _, _, _ in
            if UInt(bitPattern: pthread_self()) == watched.load(ordering: .relaxed) { allocations.add(1, ordering: .relaxed) }
        }
        var n = 0
        while n < 120 {
            ring.put(pointer, at: Double(n))
            n += 1
        }  // also when it is full. A `for` loop would allocate
        let during = allocations.load(ordering: .relaxed)
        let something = [Int](repeating: during, count: Int.random(in: 1000...2000))
        let after = allocations.load(ordering: .relaxed)
        hook.pointee = previous
        for i in 0..<2 { free(list[i].mData) }
        free(list.unsafeMutablePointer)
        #expect(during == 0)
        #expect(after > during, "the check itself does not work: \(something.count)")
        #expect(ring.lost > 0)
    }
}
private let allocations = Atomic<Int>(0)
private let watched = Atomic<UInt>(0)

@Suite struct TrackWriterTests {
    private func write(_ work: (TrackWriter, SampleRing, URL, Wishes) throws -> Void) throws -> (frames: Int64, log: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aforesaid-sound-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("timing.jsonl"), file = folder.appendingPathComponent("mic-01.caf"), wishes = Wishes()
        let writer = TrackWriter(name: "mic", log: try LineLog(log), wishes: wishes), ring = SampleRing(frames: 160_000, buffers: 100)
        try writer.start(file, rate: 8000, device: "test", ring)
        try work(writer, ring, file, wishes)
        writer.finish()
        return (try AVAudioFile(forReading: file).length, try String(contentsOf: log, encoding: .utf8))
    }

    @Test func finishingWritesWhatIsStillWaiting() throws {
        let r = try write { writer, ring, _, _ in
            for n in 0..<10 { put(ring, [[Float](repeating: 0.5, count: 800)], at: Double(n) / 10) }
            let level = writer.readLevel(reset: true)
            #expect(level.buffers == 10 && level.heard && level.peak == 0.5)
            #expect(writer.readLevel(reset: false).peak == 0)
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 1)
        }
        #expect(r.frames == 8800)
        #expect(!r.log.contains(#""type":"gap""#))
    }

    @Test func nothingIsWrittenAfterTheCutoff() throws {
        let r = try write { _, ring, _, wishes in
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0)
            wishes.pause(at: 0.1505)
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0.1)
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0.2)
        }
        #expect((1203...1205).contains(r.frames))
    }

    @Test func missingSoundIsAGap() throws {
        let r = try write { _, ring, _, _ in
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0)
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0.5)
        }
        #expect(r.frames == 1600)
        #expect(r.log.contains(#""type":"gap""#))
    }

    /// Stop follows while the devices are still closing. The sound in between must not be kept.
    @Test func stoppingDoesNotUndoAPause() throws {
        let r = try write { _, ring, _, wishes in
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0)
            wishes.pause(at: 0.1)
            put(ring, [[Float](repeating: 0.5, count: 800)], at: 0.11)
            wishes.stop(at: 0.5)
        }
        #expect(r.frames == 800)
    }
}

@Suite struct WishesTests {
    @Test func onlyARealResumeMovesTheEndLater() {
        let w = Wishes()
        w.pause(at: 1)
        let old = w.resume()
        w.pause(at: 3)
        #expect(w.end == 1 && w.pauseWanted)
        #expect(!w.mayResume(old) && w.end == 1)
        let new = w.resume()
        #expect(w.end == 1)
        #expect(w.mayResume(new) && w.end == .infinity)
        w.stop(at: 5)
        #expect(!w.mayResume(w.resume()) && w.end == 5)
    }
}
