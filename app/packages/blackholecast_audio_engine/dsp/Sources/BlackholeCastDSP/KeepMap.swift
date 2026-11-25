/// A run of source frames that is played, and where it lands in the output.
public struct Segment: Equatable {
    public var index: Int
    public var source: Range<Int64>
    /// Output frame at which this segment starts.
    public var outputStart: Int64
    /// A cut lies right before it (it needs a fade in).
    public var followsCut: Bool
    /// A cut lies right after it (it needs a fade out).
    public var precedesCut: Bool
}

/// Where a seek lands: a kept source frame, as segment and offset in it.
public struct SegmentPosition: Equatable {
    public var index: Int
    public var offset: Int64
    public var source: Int64
}

/// The source ranges to play (everything but the cuts), built incrementally.
///
/// Frames are source frames at the PCM sample rate. Cuts arrive in order from
/// `SilenceDetector`; `knownFrames` is how much of the source they settle
/// (everything, once `finish` is called). Answers about frames before
/// `knownFrames` never change when more is appended.
public struct KeepMap {
    public init() {}

    /// Removed source ranges, ordered, non-empty, not touching.
    public private(set) var cuts: [Range<Int64>] = []
    /// Source frames settled so far.
    public private(set) var knownFrames: Int64 = 0
    public private(set) var isFinished = false

    /// Frames removed before cut i (sum of the earlier cuts' lengths).
    private var before: [Int64] = []
    public private(set) var trimmedFrames: Int64 = 0

    /// Output length of the known part.
    public var outputFrames: Int64 { knownFrames - trimmedFrames }

    /// Adds the next cuts and settles the source up to `decidedFrames`.
    public mutating func append(cuts new: [Range<Int64>], decidedFrames: Int64) {
        precondition(!isFinished, "KeepMap is finished")
        for cut in new {
            precondition(!cut.isEmpty, "empty cut")
            precondition(cut.lowerBound >= (cuts.last?.upperBound ?? 0), "cuts out of order")
            precondition(cut.upperBound <= decidedFrames, "cut beyond the decided frames")
            if let last = cuts.last, last.upperBound == cut.lowerBound {
                cuts[cuts.count - 1] = last.lowerBound..<cut.upperBound
            } else {
                before.append(trimmedFrames)
                cuts.append(cut)
            }
            trimmedFrames += Int64(cut.count)
        }
        knownFrames = max(knownFrames, decidedFrames)
    }

    /// Settles the whole source, `totalFrames` long.
    public mutating func finish(totalFrames: Int64) {
        precondition(totalFrames >= knownFrames, "total below the known frames")
        knownFrames = totalFrames
        isFinished = true
    }

    /// The kept ranges, in order.
    public var segments: [Segment] {
        var out: [Segment] = []
        var pos: Int64 = 0
        func add(_ r: Range<Int64>) {
            out.append(Segment(
                index: out.count, source: r, outputStart: r.lowerBound - removed(before: r.lowerBound),
                followsCut: r.lowerBound > 0, precedesCut: r.upperBound < knownFrames))
        }
        for cut in cuts {
            if cut.lowerBound > pos { add(pos..<cut.lowerBound) }
            pos = cut.upperBound
        }
        if knownFrames > pos { add(pos..<knownFrames) }
        return out
    }

    /// Frames removed from [0, source).
    private func removed(before source: Int64) -> Int64 {
        let s = min(max(source, 0), knownFrames)
        // Cuts that start before s.
        var lo = 0, hi = cuts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cuts[mid].lowerBound < s { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return 0 }
        let cut = cuts[lo - 1]
        return before[lo - 1] + min(Int64(cut.count), s - cut.lowerBound)
    }

    /// Output frame at which a source frame plays; a frame inside a cut maps
    /// to where the next kept frame plays.
    public func outputFrame(forSource source: Int64) -> Int64 {
        min(max(source, 0), knownFrames) - removed(before: source)
    }

    /// Source frame that plays at an output frame.
    public func sourceFrame(forOutput output: Int64) -> Int64 {
        // Cuts whose output position is at or before `output`.
        var lo = 0, hi = cuts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cuts[mid].lowerBound - before[mid] <= output { lo = mid + 1 } else { hi = mid }
        }
        let removedBefore = lo == 0 ? 0 : before[lo - 1] + Int64(cuts[lo - 1].count)
        return output + removedBefore
    }

    /// Seek: the segment and offset of the first kept frame at or after
    /// `source`. Nil when there is none (past the known end, or the rest is
    /// cut).
    public func locate(source: Int64) -> SegmentPosition? {
        guard source >= 0, source < knownFrames else { return nil }
        var target = source
        // The cut containing source, if any.
        var lo = 0, hi = cuts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cuts[mid].lowerBound <= source { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, cuts[lo - 1].contains(source) { target = cuts[lo - 1].upperBound }
        guard target < knownFrames else { return nil }
        // Cuts that end at or before target precede its segment.
        lo = 0
        hi = cuts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cuts[mid].upperBound <= target { lo = mid + 1 } else { hi = mid }
        }
        let leadingCut = cuts.first?.lowerBound == 0
        let index = lo - (leadingCut ? 1 : 0)
        let segmentStart = lo == 0 ? 0 : cuts[lo - 1].upperBound
        return SegmentPosition(index: index, offset: target - segmentStart, source: target)
    }

    /// Frames removed before a source frame.
    public func trimmedFrames(beforeSource source: Int64) -> Int64 {
        removed(before: source)
    }

    /// The kept audio of `source` (the whole source from frame 0), with
    /// fades of `fadeFrames` at every cut.
    public func render(source: [Float], fadeFrames: Int) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(Int(max(outputFrames, 0)))
        for segment in segments {
            let lo = Int(segment.source.lowerBound)
            let hi = min(Int(segment.source.upperBound), source.count)
            guard lo < hi else { continue }
            var piece = Array(source[lo..<hi])
            Fade.apply(to: &piece, fadeIn: segment.followsCut, fadeOut: segment.precedesCut, fadeFrames: fadeFrames)
            out += piece
        }
        return out
    }
}
