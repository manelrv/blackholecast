import XCTest
@testable import BlackholeCastDSP

final class TrimPlannerTests: XCTestCase {
    private let fade = 80

    /// Speech-like test signal: tones separated by silences of different lengths.
    private func signal() -> [Float] {
        tone(1.0) + gap(1.5) + tone(0.8, hz: 330) + gap(0.3) + tone(0.5)
            + gap(2.0) + tone(1.2, hz: 440) + gap(0.9)
    }

    /// Feeds `samples` in `chunk`-sized pieces, then finishes; returns the runs.
    private func plan(_ samples: [Float], _ p: SilenceParameters?, chunk: Int, origin: Int64 = 0) -> ([PlayRun], TrimPlanner) {
        let planner = TrimPlanner(sampleRate: rate, parameters: p, origin: origin, fadeFrames: fade)
        var runs: [PlayRun] = []
        var i = 0
        while i < samples.count {
            runs += planner.process(Array(samples[i..<min(i + chunk, samples.count)]))
            i += chunk
        }
        return (runs + planner.finish(), planner)
    }

    /// What the runs play, with their fades.
    private func render(_ runs: [PlayRun], _ samples: [Float], origin: Int64 = 0) -> [Float] {
        var out: [Float] = []
        for run in runs {
            var piece = Array(samples[Int(run.source.lowerBound - origin)..<Int(run.source.upperBound - origin)])
            Fade.apply(to: &piece, fadeIn: run.fadeIn, fadeOut: run.fadeOut, fadeFrames: fade)
            out += piece
        }
        return out
    }

    func testRunsEqualTheWholeFileRenderForAnyChunking() {
        let s = signal()
        let d = SilenceDetector(sampleRate: rate, parameters: light)
        var map = KeepMap()
        map.append(cuts: d.process(s) + d.finish(), decidedFrames: Int64(s.count))
        map.finish(totalFrames: Int64(s.count))
        let expected = map.render(source: s, fadeFrames: fade)
        XCTAssertLessThan(expected.count, s.count - 16_000, "the signal has silence to cut")
        for chunk in [1, 79, 160, 1_000, 4_096, 7_777, 100_000] {
            let (runs, _) = plan(s, light, chunk: chunk)
            XCTAssertEqual(render(runs, s), expected, "chunk \(chunk)")
        }
    }

    func testRunsAreOrderedDisjointAndInsideTheSource() {
        let s = signal()
        let (runs, _) = plan(s, TrimLevel.strong.parameters, chunk: 3_000)
        var end: Int64 = 0
        for run in runs {
            XCTAssertGreaterThanOrEqual(run.source.lowerBound, end)
            XCTAssertFalse(run.source.isEmpty)
            end = run.source.upperBound
        }
        XCTAssertLessThanOrEqual(end, Int64(s.count))
    }

    func testOffPlaysEverythingWithoutFades() {
        let s = signal()
        let (runs, planner) = plan(s, nil, chunk: 5_000)
        XCTAssertEqual(render(runs, s), s)
        XCTAssertTrue(runs.allSatisfy { !$0.fadeIn && !$0.fadeOut })
        XCTAssertEqual(planner.trimmedFrames, 0)
    }

    func testRunsAreReadyAheadOfTheEndNotOnlyAtFinish() {
        let planner = TrimPlanner(sampleRate: rate, parameters: light, origin: 0, fadeFrames: fade)
        let runs = planner.process(tone(2))
        XCTAssertFalse(runs.isEmpty)
        XCTAssertLessThanOrEqual(runs.last!.source.upperBound, Int64(2 * rate) - Int64(fade))
    }

    func testAnOpenSilenceHoldsItsFramesBackUntilItEnds() {
        let planner = TrimPlanner(sampleRate: rate, parameters: light, origin: 0, fadeFrames: fade)
        _ = planner.process(tone(1))
        let during = planner.process(gap(2))
        // Nothing of the silence is released while it may still become a cut.
        XCTAssertTrue(during.allSatisfy { $0.source.upperBound <= frames(1) })
        let after = planner.process(tone(1, from: 3 * rate))
        let covered = after.first!.source
        XCTAssertLessThan(covered.lowerBound, frames(1) + frames(0.2))
    }

    func testOriginShiftsEverythingToSourceFrames() {
        let s = signal()
        let origin: Int64 = 123_456
        let (runs, planner) = plan(s, light, chunk: 4_000, origin: origin)
        let (base, _) = plan(s, light, chunk: 4_000)
        XCTAssertEqual(runs.map { $0.source }, base.map { ($0.source.lowerBound + origin)..<($0.source.upperBound + origin) })
        XCTAssertEqual(planner.sourceFrame(forOutput: 0), origin)
        XCTAssertEqual(planner.sourceFrame(forOutput: 100), origin + 100)
    }

    func testOutputToSourceMappingSkipsCutsAndCountsTrimmedFrames() {
        let s = signal()
        let (runs, planner) = plan(s, light, chunk: 4_000)
        let played = render(runs, s).count
        XCTAssertEqual(planner.trimmedFrames, Int64(s.count - played))
        // The first cut: the output frame where it starts maps past it.
        let first = runs[0].source.upperBound
        XCTAssertEqual(planner.sourceFrame(forOutput: first - 1), first - 1)
        XCTAssertEqual(planner.sourceFrame(forOutput: first), runs[1].source.lowerBound)
        XCTAssertEqual(planner.trimmedFrames(beforeSource: first - 1), 0)
        XCTAssertEqual(planner.trimmedFrames(beforeSource: runs[1].source.lowerBound), runs[1].source.lowerBound - first)
        XCTAssertEqual(planner.trimmedFrames(beforeSource: Int64(s.count)), planner.trimmedFrames)
    }

    func testEmptyInput() {
        let planner = TrimPlanner(sampleRate: rate, parameters: light, origin: 0, fadeFrames: fade)
        XCTAssertTrue(planner.process([]).isEmpty)
        XCTAssertTrue(planner.finish().isEmpty)
    }
}

final class CutIndexTests: XCTestCase {
    func testResolvesAFrameInsideACutToTheNextKeptFrame() {
        var index = CutIndex()
        index.add([1_000..<3_000, 5_000..<5_500])
        XCTAssertEqual(index.resolve(500), 500)
        XCTAssertEqual(index.resolve(1_000), 3_000)
        XCTAssertEqual(index.resolve(2_999), 3_000)
        XCTAssertEqual(index.resolve(3_000), 3_000)
        XCTAssertEqual(index.resolve(5_200), 5_500)
        XCTAssertEqual(index.resolve(9_000), 9_000)
    }

    func testOverlappingAndRepeatedCutsMerge() {
        var index = CutIndex()
        index.add([5_000..<6_000, 1_000..<2_000])
        index.add([1_500..<2_500, 5_000..<6_000, 2_500..<2_600])
        XCTAssertEqual(index.cuts, [1_000..<2_600, 5_000..<6_000])
        XCTAssertEqual(index.resolve(2_000), 2_600)
    }

    func testClearForgetsEverything() {
        var index = CutIndex()
        index.add([1_000..<3_000])
        index.removeAll()
        XCTAssertEqual(index.resolve(2_000), 2_000)
    }
}
