import Foundation

public func decibels(_ value: Float) -> String {
    value > 0 ? String(format: "%.0f dB", 20 * log10(value)) : "silent"
}

/// Turns measurements into plain findings. A track passes only if it contains real sound.
public enum Verdict {
    public static func track(_ s: TrackStats, name: String, whenSilent: String) -> (ok: Bool, text: String) {
        if s.buffers == 0 { return (false, "\(name): no audio data arrived at all. \(whenSilent)") }
        let length = String(format: "%.0f s", s.seconds)
        if s.nonZeroFrames == 0 { return (false, "\(name): \(length) recorded, but every sample is zero. \(whenSilent)") }
        let level = "average \(decibels(s.rms)), peak \(decibels(s.peak))"
        if s.peak < 0.003 { return (false, "\(name): \(length) recorded, but it is almost silent (\(level)).") }
        return (true, "\(name): \(length) recorded with sound (\(level)).")
    }

    public static func copies(_ value: Double?) -> String? {
        guard let value, value > 0.9 else { return nil }
        return String(format: "The two tracks are nearly the same (%.2f of 1). Either the call is playing through speakers, "
            + "or the remote track contains the microphone.", value)
    }
}
