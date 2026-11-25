import XCTest
@testable import BlackholeCastDSP

final class FadeTests: XCTestCase {
    func testFrameCount() {
        XCTAssertEqual(Fade.frames(sampleRate: 44_100, milliseconds: 15), 662)
        XCTAssertEqual(Fade.frames(sampleRate: 16_000, milliseconds: 10), 160)
    }

    func testRampsReachZeroAtTheCutAndLeaveTheRestAlone() {
        var a = [Float](repeating: 1, count: 8)
        Fade.apply(to: &a, fadeIn: true, fadeOut: false, fadeFrames: 4)
        XCTAssertEqual(a, [0, 0.25, 0.5, 0.75, 1, 1, 1, 1])
        var b = [Float](repeating: 1, count: 8)
        Fade.apply(to: &b, fadeIn: false, fadeOut: true, fadeFrames: 4)
        XCTAssertEqual(b, [1, 1, 1, 1, 0.75, 0.5, 0.25, 0])
        var c = [Float](repeating: 1, count: 8)
        Fade.apply(to: &c, fadeIn: false, fadeOut: false, fadeFrames: 4)
        XCTAssertEqual(c, [Float](repeating: 1, count: 8))
    }

    func testBufferShorterThanTheFadesStaysBounded() {
        var s = [Float](repeating: 1, count: 5)
        Fade.apply(to: &s, fadeIn: true, fadeOut: true, fadeFrames: 10)
        XCTAssertEqual(s.count, 5)
        XCTAssertTrue(s.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertEqual(s.first, 0)
        XCTAssertEqual(s.last, 0)
        var empty: [Float] = []
        Fade.apply(to: &empty, fadeIn: true, fadeOut: true, fadeFrames: 10)
        XCTAssertEqual(empty, [])
    }

    private func maxStep(_ x: [Float]) -> Float {
        zip(x, x.dropFirst()).map { abs($0 - $1) }.max() ?? 0
    }

    func testFadedJoinIsContinuousWhereAHardJoinClicks() {
        // A pure tone cut at an arbitrary phase.
        let pcm = tone(1)
        var m = KeepMap()
        m.append(cuts: [4_001..<9_003], decidedFrames: Int64(pcm.count))
        m.finish(totalFrames: Int64(pcm.count))
        let fade = Fade.frames(sampleRate: rate, milliseconds: 10)
        let faded = m.render(source: pcm, fadeFrames: fade)
        let hard = m.render(source: pcm, fadeFrames: 0)
        XCTAssertEqual(faded.count, Int(m.outputFrames))
        XCTAssertEqual(hard.count, Int(m.outputFrames))
        // The tone alone never steps more than 2*pi*200/16000*0.5 = 0.039.
        XCTAssertLessThan(maxStep(faded), 0.045)
        XCTAssertGreaterThan(maxStep(hard), 0.1)
        // Outside the fades the output is the source, untouched.
        XCTAssertEqual(faded[100], pcm[100])
        XCTAssertEqual(faded[faded.count - 100], pcm[pcm.count - 100])
    }

    func testRenderMatchesKeepMapLengthAndOrder() {
        let pcm = tone(1) + gap(1) + tone(1)
        var m = KeepMap()
        m.append(cuts: cuts(pcm, light), decidedFrames: Int64(pcm.count))
        m.finish(totalFrames: Int64(pcm.count))
        let out = m.render(source: pcm, fadeFrames: Fade.frames(sampleRate: rate, milliseconds: 15))
        XCTAssertEqual(out.count, pcm.count - 10_400)
        // Tone before and after the gap survives.
        XCTAssertEqual(out[8_000], pcm[8_000])
        XCTAssertEqual(out[out.count - 8_000], pcm[pcm.count - 8_000])
    }
}
