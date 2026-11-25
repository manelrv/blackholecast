import Foundation

/// How silence is found and shortened. Times are in seconds.
public struct SilenceParameters: Equatable {
    /// A window whose RMS is strictly below this level (dB, full scale = 0)
    /// is silent.
    public var thresholdDb: Double
    /// A run of silence at least this long is shortened; shorter runs stay.
    public var minSilence: Double
    /// Silence left in place when a run is shortened (half on each side).
    public var keptSilence: Double

    public init(thresholdDb: Double, minSilence: Double, keptSilence: Double) {
        self.thresholdDb = thresholdDb
        self.minSilence = minSilence
        self.keptSilence = keptSilence
    }
}

/// Silence trimming strength; values start from the prototype (listen-better L4).
public enum TrimLevel: String, CaseIterable {
    case off, light, medium, strong

    public var parameters: SilenceParameters? {
        switch self {
        case .off: return nil
        case .light: return SilenceParameters(thresholdDb: -50, minSilence: 0.6, keptSilence: 0.35)
        case .medium: return SilenceParameters(thresholdDb: -45, minSilence: 0.4, keptSilence: 0.2)
        case .strong: return SilenceParameters(thresholdDb: -40, minSilence: 0.25, keptSilence: 0.1)
        }
    }
}

/// Finds the source frame ranges to remove from mono float PCM, fed chunk by
/// chunk in any sizes (the result does not depend on the chunking).
///
/// The signal is cut into windows (10 ms by default) aligned to frame 0; a
/// window is silent when its RMS is below the threshold. A run of silent
/// windows of at least `minSilence` is cut down to `keptSilence`: the middle
/// is removed, half the kept silence stays on each side. A run is only known
/// when it ends (sound resumes, or `finish()`), so a cut is reported then;
/// `decidedFrames` says how much of the source is settled.
public final class SilenceDetector {
    private let windowFrames: Int
    private let minFrames: Int64
    private let keptFrames: Int64
    private let thresholdDb: Double

    private var sumSquares = 0.0
    private var inWindow = 0
    private var runStart: Int64?
    private var runEnd: Int64 = 0

    /// Frames fed so far.
    public private(set) var framesProcessed: Int64 = 0
    /// Source frames before this can no longer be part of a cut that has not
    /// been reported (an open run of silence holds this back to its start).
    public private(set) var decidedFrames: Int64 = 0

    public init(sampleRate: Int, parameters: SilenceParameters, windowSeconds: Double = 0.01) {
        windowFrames = max(1, Int((Double(sampleRate) * windowSeconds).rounded()))
        minFrames = Int64((parameters.minSilence * Double(sampleRate)).rounded())
        keptFrames = Int64((parameters.keptSilence * Double(sampleRate)).rounded())
        thresholdDb = parameters.thresholdDb
    }

    /// RMS level of `samples` in dB (full scale = 0); -infinity for silence.
    public static func rmsDb(of samples: [Float]) -> Double {
        guard !samples.isEmpty else { return -.infinity }
        var sum = 0.0
        for s in samples { sum += Double(s) * Double(s) }
        return levelDb(sumSquares: sum, count: samples.count)
    }

    /// The one RMS-to-dB formula: level of `count` samples whose squares add
    /// up to `sumSquares` (full scale = 0); -infinity for silence.
    private static func levelDb(sumSquares: Double, count: Int) -> Double {
        let rms = (sumSquares / Double(count)).squareRoot()
        return rms == 0 ? -.infinity : 20 * log10(rms)
    }

    /// Feeds the next samples; returns the cuts that became known, in order.
    public func process(_ samples: [Float]) -> [Range<Int64>] {
        var out: [Range<Int64>] = []
        for s in samples {
            sumSquares += Double(s) * Double(s)
            inWindow += 1
            framesProcessed += 1
            if inWindow == windowFrames { closeWindow(&out) }
        }
        return out
    }

    /// Ends the stream: evaluates a partial last window and closes an open
    /// run. Returns the cuts that became known.
    public func finish() -> [Range<Int64>] {
        var out: [Range<Int64>] = []
        if inWindow > 0 { closeWindow(&out) }
        closeRun(&out)
        decidedFrames = framesProcessed
        return out
    }

    private func closeWindow(_ out: inout [Range<Int64>]) {
        let end = framesProcessed
        let start = end - Int64(inWindow)
        let db = SilenceDetector.levelDb(sumSquares: sumSquares, count: inWindow)
        sumSquares = 0
        inWindow = 0
        if db < thresholdDb {
            if runStart == nil { runStart = start }
            runEnd = end
            decidedFrames = runStart!
        } else {
            closeRun(&out)
            decidedFrames = end
        }
    }

    private func closeRun(_ out: inout [Range<Int64>]) {
        guard let start = runStart else { return }
        runStart = nil
        let length = runEnd - start
        guard length >= minFrames, length > keptFrames else { return }
        let head = keptFrames / 2
        let tail = keptFrames - head
        out.append((start + head)..<(runEnd - tail))
    }
}
