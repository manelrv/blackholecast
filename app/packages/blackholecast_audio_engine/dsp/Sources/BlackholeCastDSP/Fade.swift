/// Short linear fades that hide the join at a cut.
public enum Fade {
    /// Frames in `milliseconds` at `sampleRate`.
    public static func frames(sampleRate: Int, milliseconds: Double) -> Int {
        Int(((Double(sampleRate) * milliseconds) / 1000).rounded())
    }

    /// Fades the start in and/or the end out of one kept segment, over
    /// `fadeFrames`. The gain is 0 at the cut frame and steps 1/fadeFrames;
    /// in a buffer shorter than both fades the gains multiply.
    public static func apply(to samples: inout [Float], fadeIn: Bool, fadeOut: Bool, fadeFrames: Int) {
        guard fadeFrames > 0, !samples.isEmpty else { return }
        let n = Float(fadeFrames)
        let count = samples.count
        if fadeIn {
            for i in 0..<min(fadeFrames, count) { samples[i] *= Float(i) / n }
        }
        if fadeOut {
            for j in 0..<min(fadeFrames, count) { samples[count - 1 - j] *= Float(j) / n }
        }
    }
}
