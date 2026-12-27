import Foundation

/// Where every recorded sample belongs in the recording. Used to transcribe and to play, so both always agree.
/// Times are seconds from the start of the recording, on a clock that never jumps.
public struct Timeline: Equatable, Sendable {
    public struct Span: Equatable, Sendable {
        public var track: String
        public var file: String
        public var rate: Double
        public var frames: Range<Int>
        public var start: Double
        public var end: Double
    }

    /// In order of time within each track, and never overlapping there.
    public private(set) var spans: [Span] = []
    public private(set) var end = 0.0
    /// The log or some audio is missing, so parts of the recording may be absent.
    public private(set) var problems: [String] = []
    private let pauses: [ClosedRange<Double>]
    /// The recording has ended, so nothing will be added.
    public private(set) var isFinished = false

    /// `length` returns the frames and rate of a file, or nil if it cannot be read.
    public init(log: Data, length: (String) -> (frames: Int, rate: Double)?) {
        var pauses: [(from: Double, to: Double)] = []
        struct File: Sendable {
            var track: String
            var name: String
            var anchors: [(frame: Int, at: Double)] = []
        }
        var files: [File] = [], logEnd: Double?, damaged = false
        for line in log.split(separator: 0x0A) {
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = o["type"] as? String
            else {
                damaged = true
                continue
            }
            switch type {
            case "file":
                guard let track = o["track"] as? String, let name = o["file"] as? String, !name.contains("/"), !name.hasPrefix(".")
                else {
                    damaged = true
                    continue
                }
                files.append(File(track: track, name: name))
            case "anchor":
                guard let i = files.firstIndex(where: { $0.name == o["file"] as? String }), let frame = o["frame"] as? Int,
                    let at = o["at"] as? Double, at.isFinite, frame >= (files[i].anchors.last?.frame ?? 0)
                else {
                    damaged = true
                    continue
                }
                files[i].anchors.append((frame, at))
            case "paused": if let at = o["at"] as? Double { pauses.append((at, .infinity)) }
            case "resumed": if let at = o["at"] as? Double, !pauses.isEmpty { pauses[pauses.count - 1].to = at }
            case "end": logEnd = o["at"] as? Double
            default: break
            }
        }
        self.pauses = pauses.map { $0.from...max($0.from, $0.to) }
        if damaged { problems.append("Part of timing.jsonl is damaged.") }
        for f in files {
            guard let (frames, rate) = length(f.name), rate > 0 else {
                problems.append("\(f.name) cannot be read.")
                continue
            }
            guard !f.anchors.isEmpty else {
                if frames > 0 { problems.append("\(f.name) has no known place in time.") }
                continue
            }
            if f.anchors.last!.frame > frames || f.anchors[0].frame > 0 { problems.append("Part of \(f.name) has no known place in time.") }
            for (i, a) in f.anchors.enumerated() {
                let next = i + 1 < f.anchors.count ? f.anchors[i + 1] : nil
                let last = min(next?.frame ?? frames, frames)
                guard last > a.frame else { continue }
                var stop = a.at + Double(last - a.frame) / rate
                // Two clocks never agree exactly. A tiny difference is spread over the span; a larger one is a real hole.
                if let next, abs(next.at - stop) <= TrackClock.tolerance { stop = next.at }
                spans.append(Span(track: f.track, file: f.name, rate: rate, frames: a.frame..<last, start: a.at, end: stop))
            }
        }
        let lastSample = spans.map(\.end).max() ?? 0
        if logEnd == nil { problems.append("The recording was interrupted.") }
        end = logEnd ?? lastSample
        isFinished = logEnd != nil
        spans = Dictionary(grouping: spans, by: \.track).sorted { $0.key < $1.key }.flatMap { _, all in
            var free = 0.0
            return all.sorted { $0.start < $1.start }.compactMap { span -> Span? in
                // If the clock jumped back, the first recording of a moment wins.
                let cut = Self.trim(span, from: free, to: end)
                if let cut { free = cut.end }
                return cut
            }
        }
    }

    /// Stretches of two seconds or more in which this track has no sound although recording was not paused.
    public func missing(_ track: String) -> [ClosedRange<Double>] {
        var holes: [ClosedRange<Double>] = [], from = 0.0
        for s in spans where s.track == track {
            if s.start - from >= 2 { holes.append(from...s.start) }
            from = max(from, s.end)
        }
        if end - from >= 2 { holes.append(from...end) }
        return holes.flatMap { hole in
            var from = hole.lowerBound, parts: [ClosedRange<Double>] = []
            for p in pauses where p.upperBound > from && p.lowerBound < hole.upperBound {
                if p.lowerBound > from { parts.append(from...p.lowerBound) }
                from = min(p.upperBound, hole.upperBound)
            }
            return parts + [from...hole.upperBound]
        }.filter { $0.upperBound - $0.lowerBound >= 2 }
    }

    private static func trim(_ s: Span, from: Double, to: Double) -> Span? {
        let start = max(s.start, from), end = min(s.end, to)
        guard end - start > 1e-6 else { return nil }
        if start == s.start, end == s.end { return s }
        let perSecond = Double(s.frames.count) / (s.end - s.start)
        let first = s.frames.lowerBound + Int(((start - s.start) * perSecond).rounded())
        let last = s.frames.lowerBound + Int(((end - s.start) * perSecond).rounded())
        guard last > first else { return nil }
        return Span(track: s.track, file: s.file, rate: s.rate, frames: first..<last, start: start, end: end)
    }

    /// The track's audio as a few long stretches instead of one per anchor. Each is read and converted in one go.
    /// A stretch ends at every hole and before two clocks have drifted 10 ms apart.
    public func stretches(_ track: String) -> [Span] {
        var out: [Span] = []
        for s in spans where s.track == track {
            if var l = out.last, l.file == s.file, l.frames.upperBound == s.frames.lowerBound, abs(s.start - l.end) < 1e-6,
                abs(l.start + Double(s.frames.upperBound - l.frames.lowerBound) / s.rate - s.end) < 0.01
            {
                l.frames = l.frames.lowerBound..<s.frames.upperBound
                l.end = s.end
                out[out.count - 1] = l
            } else {
                out.append(s)
            }
        }
        return out
    }

    /// One part of a track, or nil if nothing was recorded then.
    public func part(_ track: String, from: Double, to: Double) -> Piece? {
        let inside = stretches(track).compactMap { Self.trim($0, from: from, to: to) }
        return inside.isEmpty ? nil : Piece(start: from, spans: inside)
    }

    /// Where the track's sound ends so far.
    public func end(of track: String) -> Double { spans.last { $0.track == track }?.end ?? 0 }

    /// The place in the audio files of one moment, or nil if nothing was recorded then.
    public func locate(_ track: String, at time: Double) -> (file: String, frame: Int)? {
        guard let s = spans.first(where: { $0.track == track && $0.start <= time && time < $0.end }) else { return nil }
        return (s.file, s.frames.lowerBound + Int((time - s.start) / (s.end - s.start) * Double(s.frames.count)))
    }

    public func covers(_ track: String, _ from: Double, _ to: Double) -> Bool {
        spans.contains { $0.track == track && $0.start < to && from < $0.end }
    }
}

/// A track as pieces of continuous 16 kHz audio. Long holes are left out, so an hour of pause costs nothing.
public struct Piece: Equatable, Sendable {
    public var start: Double
    public var spans: [Timeline.Span]
    public var end: Double { spans.last!.end }

    public static func split(_ stretches: [Timeline.Span], hole: Double = 5) -> [Piece] {
        var out: [Piece] = []
        for s in stretches {
            if let end = out.last?.end, s.start - end < hole {
                out[out.count - 1].spans.append(s)
            } else {
                out.append(Piece(start: s.start, spans: [s]))
            }
        }
        return out
    }

    /// Sample positions are rounded from the time itself, never added up, so nothing drifts over a long recording.
    public func position(_ time: Double, rate: Double = 16000) -> Int { Int((time * rate).rounded()) - Int((start * rate).rounded()) }
}
