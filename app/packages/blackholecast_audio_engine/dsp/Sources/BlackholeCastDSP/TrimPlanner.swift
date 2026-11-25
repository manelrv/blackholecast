/// A run of source frames to play, with the fades its edges need.
public struct PlayRun: Equatable {
    /// Absolute source frames (the planner's `origin` included).
    public var source: Range<Int64>
    /// A cut lies right before it.
    public var fadeIn: Bool
    /// A cut lies right after it.
    public var fadeOut: Bool

    public init(source: Range<Int64>, fadeIn: Bool, fadeOut: Bool) {
        self.source = source
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
    }
}

/// Turns mono PCM fed chunk by chunk into the runs to schedule, running the
/// silence detector and the keep-map with lookahead: a frame is released only
/// once it is settled, so a silence still open (it may become a cut) holds
/// its frames back, and the last `fadeFrames` before the settled point are
/// held too, so a cut that starts there can still fade the end of the run.
///
/// The concatenation of the runs, with their fades applied, equals
/// `KeepMap.render` of the whole source, whatever the chunking. Analysis
/// starts at `origin` (a seek or a rebuild starts a new planner there);
/// without `parameters` (trim off) every frame is released at once, unfaded.
public final class TrimPlanner {
    private let detector: SilenceDetector?
    private let fadeFrames: Int64
    /// Absolute source frame of the first frame fed.
    public let origin: Int64
    /// Cuts and output mapping, in frames relative to `origin`.
    public private(set) var keepMap = KeepMap()
    private var fed: Int64 = 0
    /// Relative frames before this have been released.
    private var released: Int64 = 0
    private var pendingFadeIn = false

    public init(sampleRate: Int, parameters: SilenceParameters?, origin: Int64 = 0, fadeFrames: Int) {
        detector = parameters.map { SilenceDetector(sampleRate: sampleRate, parameters: $0) }
        self.origin = origin
        self.fadeFrames = Int64(max(fadeFrames, 0))
    }

    /// Frames removed so far (the known cuts), cumulative.
    public var trimmedFrames: Int64 { keepMap.trimmedFrames }

    /// Absolute source frames settled so far.
    public var knownFrame: Int64 { origin + keepMap.knownFrames }

    /// The removed source ranges known so far, absolute.
    public var cuts: [Range<Int64>] {
        keepMap.cuts.map { (origin + $0.lowerBound)..<(origin + $0.upperBound) }
    }

    /// Feeds the next frames; returns the runs that became ready.
    public func process(_ samples: [Float]) -> [PlayRun] {
        guard !samples.isEmpty else { return [] }
        fed += Int64(samples.count)
        guard let detector else {
            keepMap.append(cuts: [], decidedFrames: fed)
            return release(cuts: [], upTo: fed)
        }
        let found = detector.process(samples)
        keepMap.append(cuts: found, decidedFrames: detector.decidedFrames)
        return release(cuts: found, upTo: detector.decidedFrames - fadeFrames)
    }

    /// Ends the source: settles the rest and returns the last runs.
    public func finish() -> [PlayRun] {
        guard !keepMap.isFinished else { return [] }
        let found = detector?.finish() ?? []
        keepMap.append(cuts: found, decidedFrames: fed)
        keepMap.finish(totalFrames: fed)
        return release(cuts: found, upTo: fed)
    }

    /// Absolute source frame that plays at output frame `output` (counted
    /// from `origin`); a frame inside a cut plays as the next kept one.
    public func sourceFrame(forOutput output: Int64) -> Int64 {
        origin + min(keepMap.sourceFrame(forOutput: output), keepMap.knownFrames)
    }

    /// Frames removed before the absolute source frame.
    public func trimmedFrames(beforeSource source: Int64) -> Int64 {
        keepMap.trimmedFrames(beforeSource: source - origin)
    }

    private func release(cuts: [Range<Int64>], upTo settled: Int64) -> [PlayRun] {
        var runs: [PlayRun] = []
        func add(_ range: Range<Int64>, fadeOut: Bool) {
            runs.append(PlayRun(
                source: (origin + range.lowerBound)..<(origin + range.upperBound),
                fadeIn: pendingFadeIn, fadeOut: fadeOut))
            pendingFadeIn = false
        }
        for cut in cuts {
            if cut.lowerBound > released { add(released..<cut.lowerBound, fadeOut: true) }
            released = cut.upperBound
            pendingFadeIn = true
        }
        // A piece shorter than a fade waits (unless it is the last).
        let isLast = keepMap.isFinished
        if settled > released && (isLast || settled - released >= fadeFrames) {
            add(released..<settled, fadeOut: false)
            released = settled
        }
        return runs
    }
}

/// The cuts found so far in a whole file, across analyses that started at
/// different places (a seek or a rebuild starts a new one): a seek into a
/// known cut lands on the next kept frame.
public struct CutIndex {
    public init() {}

    /// Sorted, non-empty, not overlapping nor touching.
    public private(set) var cuts: [Range<Int64>] = []

    public mutating func add(_ new: [Range<Int64>]) {
        for cut in new where !cut.isEmpty {
            cuts.append(cut)
        }
        cuts.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int64>] = []
        for cut in cuts {
            if let last = merged.last, cut.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, cut.upperBound)
            } else {
                merged.append(cut)
            }
        }
        cuts = merged
    }

    public mutating func removeAll() { cuts.removeAll() }

    /// `frame`, or the end of the cut that contains it.
    public func resolve(_ frame: Int64) -> Int64 {
        var lo = 0, hi = cuts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cuts[mid].lowerBound <= frame { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, cuts[lo - 1].contains(frame) { return cuts[lo - 1].upperBound }
        return frame
    }
}
