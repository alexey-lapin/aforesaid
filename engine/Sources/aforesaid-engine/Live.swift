import AVFoundation
import AforesaidCore
import FluidAudio
import Foundation
import GigaAM

/// Who is speaking on the others' track, about a second after it was said. One session for the whole recording, so that
/// everybody keeps their number.
struct LiveSpeakers {
    private let diarizer: Nemotron3Diarizer
    /// Which time each part of the session belongs to. Long silence is left out.
    private var places: [(sample: Int, time: Double, count: Int)] = []
    private var sent = 0
    private var probabilities: [Float] = []
    /// Everything before this has been passed on.
    private var heard = 0.0
    /// Read at once at most, so that text does not wait after an interruption.
    private static let most = 60.0
    private(set) var keepsUp = true

    init(_ diarizer: Nemotron3Diarizer) { self.diarizer = diarizer }

    /// Passes on new sound. `now` can be later than the end of the track when the others are silent.
    mutating func listen(_ timeline: Timeline, _ folder: URL, until now: Double, over: Bool) throws {
        let known = min(timeline.end(of: "remote"), now), end = min(known, heard + Self.most)
        keepsUp = end >= known
        for piece in Piece.split(timeline.part("remote", from: heard, to: end).map { $0.spans } ?? [], hole: 1) {
            if piece.start > heard + 1 || places.isEmpty { try rest() }
            if places.last.map({ abs($0.time + Double(sent - $0.sample) / 16000 - piece.start) > 0.02 }) ?? true {
                places.append((sent, piece.start, 0))
            }
            let samples = try render(piece, from: folder)
            places[places.count - 1].count += samples.count
            try pass(samples)
            heard = piece.end
        }
        guard keepsUp else {
            heard = max(heard, end)  // everything before a later sound is known, also that there was none
            return
        }
        // The last words are only answered once something follows them.
        if over || now - heard > 1 { try rest() }
    }

    private var rested = true
    private mutating func rest() throws {
        guard !rested else { return }
        try pass([Float](repeating: 0, count: 24000))
        rested = true
    }

    private mutating func pass(_ samples: [Float]) throws {
        rested = false
        for i in stride(from: 0, to: samples.count, by: 5120) {
            try autoreleasepool {
                diarizer.appendAudio(Array(samples[i..<min(i + 5120, samples.count)]))
                for chunk in try diarizer.processBufferedAudio() { probabilities += chunk.probabilities }
            }
        }
        sent += samples.count
    }

    /// The speakers between two moments, or nil if that is not known yet.
    func turns(_ from: Double, _ to: Double) -> [SpeakerTurn]? {
        let frames = probabilities.count / 8
        // A moment that was left out has no answer of its own. It is known as soon as something after it is.
        guard let last = places.last(where: { $0.time <= to }) ?? places.first else { return rested && keepsUp ? [] : nil }
        guard last.sample / 160 + Int((min(to, heard) - last.time) * 100) <= frames, heard >= to || rested && keepsUp else { return nil }
        return places.flatMap { place -> [SpeakerTurn] in
            let length = Double(place.count) / 16000  // without the silence that was only added for the model
            let a = max(from - 1 - place.time, 0), b = min(to + 1 - place.time, length)
            guard b > a else { return [] }
            let first = min(place.sample / 160 + Int(a * 100), frames), end = min(place.sample / 160 + Int(b * 100), frames)
            guard end > first else { return [] }
            let start = place.time + Double(first - place.sample / 160) / 100
            return Nemotron3Diarizer.segments(probabilities: Array(probabilities[first * 8..<end * 8]), frameCount: end - first).map {
                SpeakerTurn($0.speakerIndex, start + Double($0.startSeconds), start + Double($0.endSeconds))
            }
        }
    }
}

/// The recorder writes sound first and then its place in time. So the lengths are read first and the places a moment later.
/// Otherwise new sound after a silence could seem to belong before it.
private func readGrowingTimeline(_ folder: URL) async throws -> Timeline {
    var lengths: [String: (frames: Int, rate: Double)] = [:]
    for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "caf" {
        lengths[file.lastPathComponent] = (try? AVAudioFile(forReading: file)).map { (Int($0.length), $0.fileFormat.sampleRate) }
    }
    try await Task.sleep(for: .milliseconds(50))
    let log = try Data(contentsOf: folder.appendingPathComponent("timing.jsonl"))
    let timeline = Timeline(log: log.prefix(through: log.lastIndex(of: 0x0A) ?? log.startIndex)) { lengths[$0] }
    // The files are closed before the end is noted, so now they can be read whole. The lengths above may lack the last words.
    return timeline.isFinished ? try readTimeline(folder) : timeline
}

/// Follows a recording that is still running, by reading its files as they grow. Ends when the recording has ended.
/// The recorder knows nothing about it and never waits for it.
func live(_ r: EngineRequest) async throws {
    guard let folder = r.folder else { throw StorageError("The request is incomplete.") }
    let models = Models(folder: r.models), speech = try await models.loadSpeech()
    var speakers = (try? await models.loadSpeakers(live: true)).map(LiveSpeakers.init)
    var tracks = ["mic": LiveTrack("mic", from: r.from?["mic"] ?? 0), "remote": LiveTrack("remote", from: r.from?["remote"] ?? 0)]
    var said: [String: LiveSegment] = [:], unnamed: [(part: LiveTrack.Part, heard: Double)] = [], theirs: [TimedWord] = []
    // What the others are saying right now. The microphone may hear it from the speakers.
    var saying: [TimedWord] = []
    // How far the sound of each track has come. An interruption goes on where the words end.
    var arrived = ["mic": tracks["mic"]!.from, "remote": tracks["remote"]!.from]
    var end = 0.0, grew = ContinuousClock.now, replayed = 0.0
    func show(_ track: String, _ part: LiveTrack.Part, _ heard: Double, _ state: LiveSegment.State, _ turns: [SpeakerTurn] = []) {
        let lines = LineBuilder.live(part.words, track: track, turns: turns, remote: theirs + saying)
        let segment = LiveSegment(track: track, from: part.from, end: part.end, heard: heard, state: state, lines: lines)
        // Nothing to say about silence, unless something was shown there before. The end changes all the time.
        if lines.isEmpty, said[segment.id]?.lines.isEmpty ?? true { return }
        if let old = said[segment.id], old.lines == lines, old.state == state { return }
        said[segment.id] = state == .done ? nil : segment
        say(.init(live: segment))
    }

    var sign = ContinuousClock.now - .seconds(60)
    while true {
        let round = ContinuousClock.now, timeline = try await r.replay == true ? readTimeline(folder) : readGrowingTimeline(folder)
        var now = timeline.end, finished = timeline.isFinished
        if r.replay == true {
            replayed += 0.8
            finished = replayed >= timeline.end
            now = min(now, replayed)
        }
        // Otherwise the app cannot tell silence from a program that hangs.
        if round - sign > .seconds(10) {
            sign = round
            say(.init(progress: 0))
        }
        if now > end { (end, grew) = (now, round) }
        // Paused, or the end: whatever was being said is over.
        let still = finished || round - grew > .seconds(1)
        var behind = false
        // While a sentence is being said, the speakers only need to keep up with it.
        do { try speakers?.listen(timeline, folder, until: now, over: still) } catch { speakers = nil }
        for name in ["remote", "mic"] {
            // One track can be silent because nothing arrives. The other one then says what time it is.
            let known = still ? now : max(min(timeline.end(of: name), now), now - 1)
            // Sound that arrives late was taken for silence. It is read after all.
            let physical = min(timeline.end(of: name), now)
            if physical > arrived[name]!, let part = timeline.part(name, from: arrived[name]!, to: physical) {
                tracks[name]!.goBack(to: part.spans[0].start)
            }
            arrived[name] = max(arrived[name]!, physical)
            let heard = arrived[name]!
            let from = tracks[name]!.from, until = tracks[name]!.until(known)
            guard until - from > 0.3 || still && until > from else { continue }
            var stretches: [LiveTrack.Stretch] = []
            if let part = timeline.part(name, from: from, to: until) {
                var samples = try render(part, from: folder)
                samples += [Float](repeating: 0, count: max(0, Int((until - from) * 16000) - samples.count))
                let t = try await speech.transcribe(
                    samples: samples, sampleRate: 16000,
                    segmentation: .voiceActivity(minimumPauseDuration: .milliseconds(Int(tracks[name]!.gap * 1000))))
                stretches = t.segments.map { s in
                    .init(
                        end: min(from + s.end, until),
                        words: s.words.map { TimedWord($0.text, from + $0.start, from + $0.end) }
                            // Words cannot come from a hole in the recording.
                            .filter { timeline.covers(name, $0.start, $0.end) })
                }
            }
            let result = tracks[name]!.read(stretches, until: until, over: still && until >= known)
            if until < known { behind = true }
            if name == "remote" {
                theirs = theirs.filter { $0.end > now - 60 } + result.fixed.flatMap(\.words)
                saying = result.speaking?.words ?? []
                for part in result.fixed {
                    unnamed.append((part, heard))
                    show(name, part, heard, .naming)
                }
            } else {
                for part in result.fixed { show(name, part, heard, .done) }
            }
            if let part = result.speaking { show(name, part, heard, .speaking) }
        }
        if speakers?.keepsUp == false { behind = true }
        while let (part, heard) = unnamed.first {
            guard let speakers else {
                show("remote", part, heard, .done)
                unnamed.removeFirst()
                continue
            }
            let words = part.words
            guard
                let turns = words.isEmpty
                    ? [] : speakers.turns(words[0].start, words.last!.end) ?? (finished && speakers.keepsUp ? [] : nil)
            else { break }
            show("remote", part, heard, .done, turns)
            unnamed.removeFirst()
        }
        if finished, !behind, unnamed.isEmpty { return }
        if !behind, r.replay != true { try await Task.sleep(until: round + .milliseconds(800)) }
    }
}
