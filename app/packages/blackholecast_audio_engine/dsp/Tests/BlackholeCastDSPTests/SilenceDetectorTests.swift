import XCTest
@testable import BlackholeCastDSP

final class SilenceDetectorTests: XCTestCase {
    func testLevelsUsePrototypeValues() {
        XCTAssertNil(TrimLevel.off.parameters)
        XCTAssertEqual(TrimLevel.light.parameters, SilenceParameters(thresholdDb: -50, minSilence: 0.6, keptSilence: 0.35))
        XCTAssertEqual(TrimLevel.medium.parameters, SilenceParameters(thresholdDb: -45, minSilence: 0.4, keptSilence: 0.2))
        XCTAssertEqual(TrimLevel.strong.parameters, SilenceParameters(thresholdDb: -40, minSilence: 0.25, keptSilence: 0.1))
    }

    func testToneGapToneCutsGapKeepingHalfOfKeptSilenceEachSide() {
        let pcm = tone(1) + gap(1) + tone(1)
        // kept 0.35 s = 5600 frames: 2800 stay on each side of the cut.
        XCTAssertEqual(cuts(pcm, light), [(16_000 + 2_800)..<(32_000 - 2_800)])
    }

    func testRmsDbOfKnownSignals() {
        XCTAssertEqual(SilenceDetector.rmsDb(of: dc(0.01, db: -50)), -50, accuracy: 0.01)
        XCTAssertEqual(SilenceDetector.rmsDb(of: tone(0.1, amplitude: 1)), -3.01, accuracy: 0.05)
        XCTAssertEqual(SilenceDetector.rmsDb(of: gap(0.01)), -.infinity)
    }

    func testSilenceShorterThanMinimumIsNotCutAndExactMinimumIs() {
        XCTAssertEqual(cuts(tone(1) + gap(0.59) + tone(1), light), [])
        // 0.6 s is the minimum: cut, removing 0.6 - 0.35 = 0.25 s = 4000 frames.
        let c = cuts(tone(1) + gap(0.6) + tone(1), light)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].count, 4_000)
    }

    func testThresholdEdges() {
        let p = SilenceParameters(thresholdDb: -50, minSilence: 0.6, keptSilence: 0.35)
        // Just below the threshold is silence; just above is not.
        XCTAssertEqual(cuts(tone(1) + dc(1, db: -50.5) + tone(1), p).count, 1)
        XCTAssertEqual(cuts(tone(1) + dc(1, db: -49.5) + tone(1), p), [])
        // Exactly at the threshold is not silence (strictly below cuts).
        let quiet = dc(1, db: -50)
        let at = SilenceParameters(thresholdDb: SilenceDetector.rmsDb(of: Array(quiet[0..<160])), minSilence: 0.6, keptSilence: 0.35)
        XCTAssertEqual(cuts(tone(1) + quiet + tone(1), at), [])
    }

    func testKeptSilenceIsExact() {
        let p = SilenceParameters(thresholdDb: -45, minSilence: 0.4, keptSilence: 0.1)
        let c = cuts(tone(1) + gap(2) + tone(1), p)
        XCTAssertEqual(c, [(16_000 + 800)..<(48_000 - 800)])
        XCTAssertEqual(c[0].count, Int(frames(2) - frames(0.1)))
    }

    func testStrongCutsAGapLightAndMediumKeep() {
        let pcm = tone(1) + gap(0.3) + tone(1)
        XCTAssertEqual(cuts(pcm, TrimLevel.light.parameters!), [])
        XCTAssertEqual(cuts(pcm, TrimLevel.medium.parameters!), [])
        XCTAssertEqual(cuts(pcm, TrimLevel.strong.parameters!).count, 1)
    }

    func testLeadingAndTrailingSilenceAreCut() {
        let c = cuts(gap(1) + tone(1) + gap(1), light)
        XCTAssertEqual(c, [2_800..<(16_000 - 2_800), (32_000 + 2_800)..<(48_000 - 2_800)])
    }

    func testResultDoesNotDependOnChunking() {
        let pcm = tone(0.77) + gap(1.2) + tone(0.5) + gap(0.4) + tone(0.3) + gap(0.9)
        let whole = cuts(pcm, light)
        XCTAssertEqual(whole.count, 2)
        for chunk in [1, 7, 159, 160, 161, 1_000, 4_321] {
            XCTAssertEqual(cuts(pcm, light, chunk: chunk), whole, "chunk \(chunk)")
        }
    }

    func testCutsAppearOnlyOnceSilenceEndsAndDecidedStopsAtRunStart() {
        let d = SilenceDetector(sampleRate: rate, parameters: light)
        XCTAssertEqual(d.process(tone(1) + gap(1)), [])
        XCTAssertEqual(d.framesProcessed, 32_000)
        XCTAssertEqual(d.decidedFrames, 16_000)  // the open run may still be cut
        XCTAssertEqual(d.process(tone(0.5)), [(16_000 + 2_800)..<(32_000 - 2_800)])
        XCTAssertEqual(d.decidedFrames, 40_000)
        XCTAssertEqual(d.finish(), [])
        XCTAssertEqual(d.decidedFrames, 40_000)
    }

    func testPartialFinalWindowIsEvaluatedOnFinish() {
        let d = SilenceDetector(sampleRate: rate, parameters: light)
        _ = d.process(tone(1) + [Float](repeating: 0, count: 9_700))  // 0.60625 s of silence
        let c = d.finish()
        XCTAssertEqual(c, [(16_000 + 2_800)..<(25_700 - 2_800)])
        XCTAssertEqual(d.framesProcessed, 25_700)
    }
}
