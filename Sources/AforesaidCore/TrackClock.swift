/// Follows one audio track on the recording's clock and reports what `timing.jsonl` needs to place its samples in time.
public struct TrackClock: Sendable {
    public enum Event: Equatable, Sendable {
        /// Sample `frame` of the current file was heard at `at` seconds.
        case anchor(frame: Int, at: Double)
        /// Nothing was recorded between these times.
        case gap(from: Double, to: Double)
    }

    /// Real clocks differ by well under this between two anchors. Anything more is missing or repeated audio.
    static let tolerance = 0.004

    private let anchorEvery: Double
    private var frame = 0
    private var expected: Double?
    private var anchor: (frame: Int, at: Double)?
    private var reopened = false

    public init(anchorEvery: Double = 10) { self.anchorEvery = anchorEvery }

    /// A new file begins. The break before it counts as a gap, however short.
    public mutating func newFile() {
        frame = 0
        anchor = nil
        reopened = expected != nil
    }

    public mutating func add(frames: Int, rate: Double, at: Double) -> [Event] {
        guard frames > 0, rate > 0 else { return [] }
        var events: [Event] = []
        // Measured from the last anchor, so that many small losses add up instead of disappearing one by one.
        let drift = anchor.map { at - ($0.at + Double(frame - $0.frame) / rate) } ?? 0
        if let expected, reopened ? at > expected : drift > Self.tolerance {
            events.append(.gap(from: reopened ? expected : at - drift, to: at))
        }
        reopened = false
        if anchor == nil || abs(drift) > Self.tolerance || at - anchor!.at >= anchorEvery {
            anchor = (frame, at)
            events.append(.anchor(frame: frame, at: at))
        }
        frame += frames
        expected = at + Double(frames) / rate
        return events
    }

    /// Where the track ends so far.
    public var end: Double? { expected }
}
