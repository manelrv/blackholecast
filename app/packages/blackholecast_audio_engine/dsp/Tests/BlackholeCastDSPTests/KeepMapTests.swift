import XCTest
@testable import BlackholeCastDSP

final class KeepMapTests: XCTestCase {
    private func map() -> KeepMap {
        var m = KeepMap()
        m.append(cuts: [1_000..<3_000, 5_000..<5_500], decidedFrames: 8_000)
        m.finish(totalFrames: 10_000)
        return m
    }

    func testTotalsAndSegments() {
        let m = map()
        XCTAssertEqual(m.trimmedFrames, 2_500)
        XCTAssertEqual(m.outputFrames, 7_500)
        XCTAssertEqual(m.segments, [
            Segment(index: 0, source: 0..<1_000, outputStart: 0, followsCut: false, precedesCut: true),
            Segment(index: 1, source: 3_000..<5_000, outputStart: 1_000, followsCut: true, precedesCut: true),
            Segment(index: 2, source: 5_500..<10_000, outputStart: 3_000, followsCut: true, precedesCut: false),
        ])
    }

    func testNoCutsIsOneSegmentAndIdentity() {
        var m = KeepMap()
        m.finish(totalFrames: 500)
        XCTAssertEqual(m.segments, [Segment(index: 0, source: 0..<500, outputStart: 0, followsCut: false, precedesCut: false)])
        XCTAssertEqual(m.outputFrame(forSource: 321), 321)
        XCTAssertEqual(m.sourceFrame(forOutput: 321), 321)
        XCTAssertEqual(m.trimmedFrames, 0)
    }

    func testRoundTripsAcrossCuts() {
        let m = map()
        for s in Int64(0)..<10_000 where !(1_000..<3_000).contains(s) && !(5_000..<5_500).contains(s) {
            XCTAssertEqual(m.sourceFrame(forOutput: m.outputFrame(forSource: s)), s, "source \(s)")
        }
        for o in Int64(0)..<7_500 {
            XCTAssertEqual(m.outputFrame(forSource: m.sourceFrame(forOutput: o)), o, "output \(o)")
        }
    }

    func testOutputToSourceAtBoundaries() {
        let m = map()
        XCTAssertEqual(m.sourceFrame(forOutput: 999), 999)
        XCTAssertEqual(m.sourceFrame(forOutput: 1_000), 3_000)
        XCTAssertEqual(m.sourceFrame(forOutput: 2_999), 4_999)
        XCTAssertEqual(m.sourceFrame(forOutput: 3_000), 5_500)
        XCTAssertEqual(m.outputFrame(forSource: 10_000), 7_500)
    }

    func testSeekIntoCutLandsAtNextKeptFrame() {
        let m = map()
        XCTAssertEqual(m.locate(source: 500), SegmentPosition(index: 0, offset: 500, source: 500))
        XCTAssertEqual(m.locate(source: 1_000), SegmentPosition(index: 1, offset: 0, source: 3_000))
        XCTAssertEqual(m.locate(source: 2_000), SegmentPosition(index: 1, offset: 0, source: 3_000))
        XCTAssertEqual(m.locate(source: 2_999), SegmentPosition(index: 1, offset: 0, source: 3_000))
        XCTAssertEqual(m.locate(source: 3_000), SegmentPosition(index: 1, offset: 0, source: 3_000))
        XCTAssertEqual(m.locate(source: 5_200), SegmentPosition(index: 2, offset: 0, source: 5_500))
        XCTAssertEqual(m.locate(source: 9_999), SegmentPosition(index: 2, offset: 4_499, source: 9_999))
    }

    func testSeekPastTheEndOrIntoTrailingCutHasNoKeptFrame() {
        var m = KeepMap()
        m.append(cuts: [900..<1_000], decidedFrames: 1_000)
        m.finish(totalFrames: 1_000)
        XCTAssertNil(m.locate(source: 950))
        XCTAssertNil(m.locate(source: 1_000))
        XCTAssertNil(m.locate(source: 5_000))
        XCTAssertNil(m.locate(source: -1))
    }

    func testTrimmedBeforeASourcePosition() {
        let m = map()
        XCTAssertEqual(m.trimmedFrames(beforeSource: 1_000), 0)
        XCTAssertEqual(m.trimmedFrames(beforeSource: 2_000), 1_000)
        XCTAssertEqual(m.trimmedFrames(beforeSource: 3_000), 2_000)
        XCTAssertEqual(m.trimmedFrames(beforeSource: 5_250), 2_250)
        XCTAssertEqual(m.trimmedFrames(beforeSource: 10_000), 2_500)
    }

    func testIncrementalBuildKeepsEarlierAnswers() {
        var m = KeepMap()
        m.append(cuts: [1_000..<3_000], decidedFrames: 4_000)
        XCTAssertFalse(m.isFinished)
        XCTAssertEqual(m.knownFrames, 4_000)
        XCTAssertEqual(m.segments.map(\.source), [0..<1_000, 3_000..<4_000])
        let before = m.locate(source: 2_000)
        m.append(cuts: [5_000..<5_500], decidedFrames: 7_000)
        XCTAssertEqual(m.locate(source: 2_000), before)
        XCTAssertEqual(m.trimmedFrames, 2_500)
        XCTAssertEqual(m.segments.map(\.source), [0..<1_000, 3_000..<5_000, 5_500..<7_000])
        m.finish(totalFrames: 7_000)
        XCTAssertTrue(m.isFinished)
        XCTAssertEqual(m.outputFrames, 4_500)
    }

    func testBuiltFromDetectorChunkByChunkTotalsAreExact() {
        let pcm = tone(1) + gap(1) + tone(1) + gap(0.7) + tone(0.4)
        let d = SilenceDetector(sampleRate: rate, parameters: light)
        var m = KeepMap()
        var i = 0
        while i < pcm.count {
            let new = d.process(Array(pcm[i..<min(i + 1_234, pcm.count)]))
            m.append(cuts: new, decidedFrames: d.decidedFrames)
            i += 1_234
        }
        m.append(cuts: d.finish(), decidedFrames: d.decidedFrames)
        m.finish(totalFrames: d.framesProcessed)
        // (1 - 0.35) s and (0.7 - 0.35) s removed.
        XCTAssertEqual(m.trimmedFrames, frames(1) - frames(0.35) + frames(0.7) - frames(0.35))
        XCTAssertEqual(m.outputFrames, Int64(pcm.count) - m.trimmedFrames)
    }
}
