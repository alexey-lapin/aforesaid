import Foundation

/// Measures one audio track as it is recorded. Times are seconds on the Mac's host clock.
public struct TrackStats {
    public struct Gap: Equatable { public let at: Double; public let seconds: Double }

    public private(set) var buffers = 0
    public private(set) var frames = 0
    public private(set) var seconds = 0.0
    public private(set) var peak: Float = 0
    public private(set) var nonZeroFrames = 0
    public private(set) var firstTime: Double?
    public private(set) var lastTime: Double?
    public private(set) var gaps: [Gap] = []
    public private(set) var longestZeroRun = 0.0
    /// Loudness (RMS) in 100 ms steps of the host clock, used to compare the two tracks.
    public private(set) var envelope: [Int: Float] = [:]
    private var energy = 0.0
    private var zeroRun = 0.0
    private var restarted = false
    private var binEnergy: [Int: (sum: Double, count: Int)] = [:]

    public init() {}

    public var rms: Float { frames == 0 ? 0 : Float((energy / Double(frames)).squareRoot()) }
    public var nonZeroShare: Double { frames == 0 ? 0 : Double(nonZeroFrames) / Double(frames) }

    /// The next buffer follows a restart, so any break before it counts, however short.
    public mutating func markRestart() { restarted = true }

    public mutating func add(_ samples: [Float], rate: Double, time: Double) {
        guard !samples.isEmpty, rate > 0 else { return }
        if let last = lastTime {
            let missing = time - last
            if missing > (restarted ? 0.001 : 0.02) { gaps.append(Gap(at: last, seconds: missing)) }
        }
        restarted = false
        firstTime = firstTime ?? time
        buffers += 1
        frames += samples.count
        let length = Double(samples.count) / rate
        seconds += length
        lastTime = time + length

        var bufferEnergy = 0.0
        var nonZero = 0
        for s in samples {
            let a = abs(s)
            if a > peak { peak = a }
            if s != 0 { nonZero += 1 }
            bufferEnergy += Double(s) * Double(s)
        }
        energy += bufferEnergy
        nonZeroFrames += nonZero
        zeroRun = nonZero == 0 ? zeroRun + length : 0
        longestZeroRun = max(longestZeroRun, zeroRun)

        let bin = Int((time * 10).rounded(.down))
        var entry = binEnergy[bin] ?? (0, 0)
        entry.sum += bufferEnergy
        entry.count += samples.count
        binEnergy[bin] = entry
        envelope[bin] = Float((entry.sum / Double(entry.count)).squareRoot())
    }
}

/// The strongest correlation between the loudness of two tracks, allowing a shift of up to half a second.
/// Close to 1 means that one track is a copy of the other.
public func similarity(_ a: [Int: Float], _ b: [Int: Float]) -> Double? {
    var best: Double?
    for lag in -5...5 {
        var x: [Double] = [], y: [Double] = []
        for (bin, value) in a { if let other = b[bin + lag] { x.append(Double(value)); y.append(Double(other)) } }
        guard x.count >= 20 else { continue }
        let mx = x.reduce(0, +) / Double(x.count), my = y.reduce(0, +) / Double(y.count)
        var xy = 0.0, xx = 0.0, yy = 0.0
        for i in x.indices {
            let dx = x[i] - mx, dy = y[i] - my
            xy += dx * dy; xx += dx * dx; yy += dy * dy
        }
        guard xx > 0, yy > 0 else { continue }
        best = max(best ?? -1, xy / (xx * yy).squareRoot())
    }
    return best
}
