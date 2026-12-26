import CoreAudio
import Synchronization

/// Hands sound from the audio thread to the track's queue. macOS gives the audio thread only a few milliseconds, so `put`
/// never waits, allocates memory or calls anything that might.
///
/// `@unchecked Sendable`: exactly one thread puts (the audio thread) and one takes (the track's queue). Memory is written
/// before the atomic counters that announce it, and each side writes only its own counters.
final class SampleRing: @unchecked Sendable {
    // Worked out here, because the first use of a static property would do it on the audio thread.
    private let firstBuffer = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!
    private struct Slot {
        var at = 0.0
        var frames = 0
    }

    // Plain pointers and plain loops, because Swift's collections allocate memory in debug builds.
    private let samples: UnsafeMutablePointer<Float>, room: Int
    private let slots: UnsafeMutablePointer<Slot>, slotCount: Int
    // All four only ever grow.
    private let putSlots = Atomic<Int>(0), takenSlots = Atomic<Int>(0)
    private var putFrames = 0  // audio thread only
    private let takenFrames = Atomic<Int>(0)
    private let lostBuffers = Atomic<Int>(0)

    /// Buffers that did not fit or had no usable time or data.
    var lost: Int { lostBuffers.load(ordering: .relaxed) }

    /// Buffers ready to be taken.
    var waiting: Int { putSlots.load(ordering: .acquiring) - takenSlots.load(ordering: .relaxed) }

    init(frames: Int, buffers: Int) {
        room = frames
        slotCount = buffers
        samples = .allocate(capacity: frames)
        samples.initialize(repeating: 0, count: frames)  // also makes sure that the memory is really there
        slots = .allocate(capacity: buffers)
        slots.initialize(repeating: Slot(), count: buffers)
    }

    deinit {
        samples.deallocate()
        slots.deallocate()
    }

    /// Mixes a buffer down to one channel and stores it. Whatever is left out here shows up as a gap, because the next buffer
    /// then comes later than expected. `at` is nil when macOS did not say when the sound was heard.
    func put(_ list: UnsafePointer<AudioBufferList>, at: Double?) {
        // One entry per channel, whether the device keeps channels mixed together or in separate buffers.
        var first: UnsafeMutablePointer<Float>?, second: UnsafeMutablePointer<Float>?
        var firstStep = 1, secondStep = 1, frames = 0, secondFrames = 0, channels = 0, bytes = 0
        let count = Int(list.pointee.mNumberBuffers)
        let start = UnsafeRawPointer(list).advanced(by: firstBuffer).assumingMemoryBound(to: AudioBuffer.self)
        var n = 0
        while n < count {
            let buffer = start + n
            n += 1
            bytes += Int(buffer.pointee.mDataByteSize)
            guard let data = buffer.pointee.mData, buffer.pointee.mNumberChannels > 0 else { continue }
            let step = Int(buffer.pointee.mNumberChannels), sound = data.assumingMemoryBound(to: Float.self)
            let length = Int(buffer.pointee.mDataByteSize) / 4 / step
            if channels == 0 {
                first = sound
                firstStep = step
                frames = length
                if step > 1 {
                    second = sound + 1
                    secondStep = step
                    secondFrames = length
                }
            } else if channels == 1 {
                second = sound
                secondStep = step
                secondFrames = length
            }
            channels += step
        }
        guard let first, frames > 0 else {
            if bytes > 0 { lostBuffers.add(1, ordering: .relaxed) }
            return
        }
        let slot = putSlots.load(ordering: .relaxed)
        guard let at, slot - takenSlots.load(ordering: .acquiring) < slotCount,
            putFrames + frames - takenFrames.load(ordering: .acquiring) <= room
        else {
            lostBuffers.add(1, ordering: .relaxed)
            return
        }
        // Two channels are a stereo pair. With more, the first one is a real microphone and the rest may be anything.
        let pair = channels == 2 && secondFrames == frames ? second : nil
        var i = 0
        while i < frames {
            let one = first[i * firstStep]
            samples[(putFrames + i) % room] = if let pair { (one + pair[i * secondStep]) / 2 } else { one }
            i += 1
        }
        slots[slot % slotCount] = Slot(at: at, frames: frames)
        putFrames += frames
        putSlots.store(slot + 1, ordering: .releasing)
    }

    /// The oldest buffer, or nil when there is none.
    func take() -> (at: Double, samples: [Float])? {
        let slot = takenSlots.load(ordering: .relaxed)
        guard slot < putSlots.load(ordering: .acquiring) else { return nil }
        let next = slots[slot % slotCount], from = takenFrames.load(ordering: .relaxed)
        let out = (0..<next.frames).map { samples[(from + $0) % room] }
        takenFrames.store(from + next.frames, ordering: .releasing)
        takenSlots.store(slot + 1, ordering: .releasing)
        return (next.at, out)
    }
}
