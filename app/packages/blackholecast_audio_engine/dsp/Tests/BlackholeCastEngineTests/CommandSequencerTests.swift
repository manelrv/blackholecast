import XCTest
import AVFoundation
@testable import BlackholeCastEngine

/// Commands arrive through independent tasks, in any order; the sequencer
/// runs them in the order the app numbered them.
final class CommandSequencerTests: XCTestCase {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Int64] = []
        func add(_ n: Int64) { lock.lock(); items.append(n); lock.unlock() }
        var values: [Int64] { lock.lock(); defer { lock.unlock() }; return items }
    }

    func testInOrderCommandsRunAtOnce() {
        let sequencer = CommandSequencer()
        let log = Log()
        for n in 0..<5 as Range<Int64> { sequencer.submit(session: 1, seq: n) { log.add(n) } }
        XCTAssertEqual(log.values, [0, 1, 2, 3, 4])
    }

    func testAShuffledArrivalRunsInNumberOrderOnlyOnceTheGapIsFilled() {
        let sequencer = CommandSequencer()
        let log = Log()
        for n: Int64 in [2, 3, 1] { sequencer.submit(session: 1, seq: n) { log.add(n) } }
        XCTAssertEqual(log.values, [], "0 has not arrived: nothing may run")
        sequencer.submit(session: 1, seq: 0) { log.add(0) }
        XCTAssertEqual(log.values, [0, 1, 2, 3])
    }

    func testARandomPermutationRunsSorted() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            let sequencer = CommandSequencer()
            let log = Log()
            for n in (0..<100 as Range<Int64>).shuffled(using: &generator) {
                sequencer.submit(session: 7, seq: n) { log.add(n) }
            }
            XCTAssertEqual(log.values, Array(0..<100))
        }
    }

    /// The real shape: one task per command, started in a scrambled order and
    /// with random delays, like the platform spawns them.
    func testTasksStartedInAnyOrderStillRunInNumberOrder() async {
        let sequencer = CommandSequencer()
        let log = Log()
        let order = (0..<200 as Range<Int64>).shuffled()
        await withTaskGroup(of: Void.self) { group in
            for n in order {
                group.addTask {
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 0...2_000_000))
                    sequencer.submit(session: 3, seq: n) { log.add(n) }
                }
            }
        }
        XCTAssertEqual(log.values, Array(0..<200))
    }

    func testANewSessionStartsOverAndAStaleOneIsIgnored() {
        let sequencer = CommandSequencer()
        let log = Log()
        sequencer.submit(session: 1, seq: 0) { log.add(10) }
        sequencer.submit(session: 1, seq: 2) { log.add(12) } // waits for 1 forever
        sequencer.submit(session: 2, seq: 0) { log.add(20) } // the app restarted
        sequencer.submit(session: 1, seq: 1) { log.add(11) } // late, from the dead session
        sequencer.submit(session: 2, seq: 1) { log.add(21) }
        XCTAssertEqual(log.values, [10, 20, 21])
    }

    func testADuplicateNumberIsIgnored() {
        let sequencer = CommandSequencer()
        let log = Log()
        sequencer.submit(session: 1, seq: 0) { log.add(0) }
        sequencer.submit(session: 1, seq: 0) { log.add(99) }
        sequencer.submit(session: 1, seq: 1) { log.add(1) }
        XCTAssertEqual(log.values, [0, 1])
    }
}

/// The sequencer in front of a real controller: commands that reach native
/// code swapped still apply in the order the app made them.
final class SequencedControllerTests: XCTestCase {
    func testPauseArrivingBeforeThePlayItFollowsStillEndsPausedAfterPlaying() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bhc-seq-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        let url = dir.appendingPathComponent("a.wav")
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000)!
            buffer.frameLength = 32_000
            for i in 0..<32_000 { buffer.floatChannelData![0][i] = 0.5 * Float(sin(Double(i) / 10)) }
            try file.write(from: buffer)
        }
        let sink = Recorder()
        let controller = AudioEngineController(sink: sink, offline: true)
        let sequencer = CommandSequencer()
        let done = expectation(description: "all replies")
        done.expectedFulfillmentCount = 3
        let session: Int64 = 1
        // Made in the order load (0), play (1), pause (2); they arrive 2, 1, 0.
        sequencer.submit(session: session, seq: 2) { controller.pause { _ in done.fulfill() } }
        sequencer.submit(session: session, seq: 1) { controller.play { _ in done.fulfill() } }
        sequencer.submit(session: session, seq: 0) { controller.load(path: url.path, startMs: 0) { _ in done.fulfill() } }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(sink.phases, [.loading, .ready, .playing, .paused])
        let end = expectation(description: "dispose")
        controller.dispose { _ in end.fulfill() }
        wait(for: [end], timeout: 5)
    }
}
