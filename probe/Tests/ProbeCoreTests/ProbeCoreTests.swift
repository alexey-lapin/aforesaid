import Foundation
import Testing
@testable import ProbeCore

@Suite struct CallTrackerTests {
    @Test func startsAndEndsAfterGrace() {
        var t = CallTracker(grace: 15)
        #expect(t.update(ids: [], at: 0) == nil)
        #expect(t.update(ids: ["a"], at: 1) == .started)
        #expect(t.update(ids: [], at: 5) == nil)
        #expect(t.update(ids: [], at: 15) == nil)
        #expect(t.update(ids: [], at: 16) == .ended)
        #expect(!t.inCall)
    }
    @Test func shortDropKeepsTheCall() {
        var t = CallTracker(grace: 15)
        _ = t.update(ids: ["a"], at: 0)
        #expect(t.update(ids: [], at: 5) == nil)
        #expect(t.update(ids: ["a"], at: 9) == nil)
        #expect(t.update(ids: [], at: 20) == nil)
        #expect(t.inCall)
    }
    @Test func newIDWithinGraceIsANewCall() {
        var t = CallTracker(grace: 15)
        _ = t.update(ids: ["a"], at: 0)
        _ = t.update(ids: [], at: 10)
        #expect(t.update(ids: ["b"], at: 14) == .replaced)
        #expect(t.update(ids: ["b"], at: 15) == nil)
    }
    @Test func extraIDIsTheSameCall() {
        var t = CallTracker()
        _ = t.update(ids: ["a"], at: 0)
        #expect(t.update(ids: ["a", "b"], at: 1) == nil)
        #expect(t.update(ids: ["b"], at: 2) == nil)
    }
    @Test func failedCheckNeverEndsACall() {
        var t = CallTracker(grace: 15)
        _ = t.update(ids: ["a"], at: 0)
        #expect(t.update(ids: nil, at: 60) == nil)
        #expect(t.update(ids: [], at: 61) == nil)
        #expect(t.inCall)
    }
}

@Suite struct TrackStatsTests {
    func tone(_ n: Int, _ level: Float = 0.1) -> [Float] { (0..<n).map { level * sin(Float($0) * 0.1) } }

    @Test func continuousAudioHasNoGap() {
        var s = TrackStats()
        for i in 0..<10 { s.add(tone(480), rate: 48000, time: 5 + Double(i) * 0.01) }
        #expect(s.gaps.isEmpty)
        #expect(abs(s.seconds - 0.1) < 1e-9)
    }
    @Test func jitterIsIgnoredButShortRestartIsNot() {
        var s = TrackStats()
        s.add(tone(480), rate: 48000, time: 0)
        s.add(tone(480), rate: 48000, time: 0.025)
        #expect(s.gaps.isEmpty)
        s.markRestart()
        s.add(tone(480), rate: 48000, time: 0.045)
        #expect(s.gaps.count == 1)
    }
    @Test func zerosAreFoundAndFail() {
        var s = TrackStats()
        for i in 0..<100 { s.add([Float](repeating: 0, count: 480), rate: 48000, time: Double(i) * 0.01) }
        #expect(s.nonZeroShare == 0)
        #expect(abs(s.longestZeroRun - 1) < 1e-6)
        #expect(!Verdict.track(s, name: "Remote", whenSilent: "").ok)
        #expect(!Verdict.track(TrackStats(), name: "Remote", whenSilent: "").ok)
    }
    @Test func soundPasses() {
        var s = TrackStats()
        s.add(tone(4800), rate: 48000, time: 0)
        #expect(Verdict.track(s, name: "Remote", whenSilent: "").ok)
    }
    @Test func delayedCopyIsFoundAndDifferentSoundIsNot() {
        var a: [Int: Float] = [:], b: [Int: Float] = [:], c: [Int: Float] = [:]
        for i in 0..<200 {
            let v = Float((i * 7919) % 101) / 101
            a[i] = v; b[i + 2] = v / 2; c[i] = Float((i * 6007 + 13) % 97) / 97
        }
        #expect(Verdict.copies(similarity(a, b)) != nil)
        #expect(Verdict.copies(similarity(a, c)) == nil)
    }
}
