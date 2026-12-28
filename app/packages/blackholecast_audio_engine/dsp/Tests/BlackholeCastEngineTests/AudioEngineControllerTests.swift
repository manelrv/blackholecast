import AVFoundation
import BlackholeCastDSP
import XCTest
@testable import BlackholeCastEngine

/// Records what the controller reports.
final class Recorder: EngineEventSink {
    enum Event: Equatable {
        case phase(EnginePhase)
        case position(Int64)
        case duration(Int64)
        case trimmed(Int64)
        case failure(String)
    }

    private let lock = NSLock()
    private var log: [Event] = []

    var events: [Event] { lock.lock(); defer { lock.unlock() }; return log }
    private func add(_ e: Event) { lock.lock(); log.append(e); lock.unlock() }

    func phase(_ phase: EnginePhase) { add(.phase(phase)) }
    func position(ms: Int64) { add(.position(ms)) }
    func duration(ms: Int64) { add(.duration(ms)) }
    func trimmed(ms: Int64) { add(.trimmed(ms)) }
    func failure(code: String, message: String) { add(.failure(code)) }

    var completed: Bool { events.contains(.phase(.completed)) }
    var positions: [Int64] { events.compactMap { if case .position(let p) = $0 { return p } else { return nil } } }
    var trimmedReports: [Int64] { events.compactMap { if case .trimmed(let t) = $0 { return t } else { return nil } } }
    var lastTrimmed: Int64 { trimmedReports.last ?? 0 }
    var phases: [EnginePhase] { events.compactMap { if case .phase(let p) = $0 { return p } else { return nil } } }
}

final class AudioEngineControllerTests: XCTestCase {
    private let rate = 16_000.0
    /// The render loop runs a few ticks past the end before the episode
    /// completes (about 3 × 1,024 frames).
    private let slack = 4_096.0
    private var dir: URL!
    private var sink: Recorder!
    private var controller: AudioEngineController!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("bhc-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        sink = Recorder()
        controller = AudioEngineController(sink: sink, offline: true)
    }

    override func tearDownWithError() throws {
        let c = controller!
        let done = expectation(description: "dispose")
        Task { try? await c.dispose(); done.fulfill() }
        wait(for: [done], timeout: 5)
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: Fixtures

    private func tone(_ seconds: Double, amplitude: Float = 0.5, hz: Double = 220) -> [Float] {
        (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
    }

    private func gap(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }

    /// 1 s tone, 1.5 s silence, 1 s tone, 0.8 s silence, 1 s tone: 5.3 s.
    private var speech: [Float] { tone(1) + gap(1.5) + tone(1) + gap(0.8) + tone(1) }

    private func write(_ samples: [Float], name: String = "a.wav") throws -> String {
        let url = dir.appendingPathComponent(name)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (i, s) in samples.enumerated() { buffer.floatChannelData![0][i] = s }
        try file.write(from: buffer)
        return url.path
    }

    /// A stereo file: `left` and `right` channels.
    private func writeStereo(_ left: [Float], _ right: [Float], name: String) throws -> String {
        let url = dir.appendingPathComponent(name)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count))!
        buffer.frameLength = AVAudioFrameCount(left.count)
        for i in 0..<left.count {
            buffer.floatChannelData![0][i] = left[i]
            buffer.floatChannelData![1][i] = right[i]
        }
        try file.write(from: buffer)
        return url.path
    }

    @discardableResult
    private func load(_ samples: [Float], startMs: Int64 = 0) async throws -> Int64? {
        try await controller.load(path: try write(samples), startMs: startMs)
    }

    /// Plays offline until the engine completes, or `seconds` of output.
    private func render(_ c: AudioEngineController? = nil, _ s: Recorder? = nil, seconds: Double = 30) -> [Float] {
        let c = c ?? controller!
        let s = s ?? sink!
        var out: [Float] = []
        while !s.completed, Double(out.count) < seconds * rate {
            out += c.renderOffline(frames: 1_024)
            c.tick()
            c.flush()
        }
        return out
    }

    private func rms(_ samples: ArraySlice<Float>) -> Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }

    // MARK: Tests

    func testLoadReportsTheSourceDurationAndIsReadyNotPlaying() async throws {
        let duration = try await load(speech)
        XCTAssertEqual(duration, 5_300)
        XCTAssertEqual(sink.events, [.phase(.loading), .duration(5_300), .position(0), .phase(.ready)])
    }

    func testLoadAtAStartPositionReportsItAsSourceTime() async throws {
        try await load(speech, startMs: 2_000)
        XCTAssertEqual(sink.positions, [2_000])
    }

    func testTrimOffPlaysTheWholeFileAndCompletes() async throws {
        try await load(speech)
        try await controller.play()
        let out = render()
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(Double(out.count), 5.3 * rate, accuracy: slack)
        XCTAssertEqual(sink.lastTrimmed, 0)
        XCTAssertEqual(sink.positions.last, 5_300)
        XCTAssertEqual(sink.phases, [.loading, .ready, .playing, .completed])
    }

    func testTrimmingShortensTheOutputByTheReportedTrimmedTime() async throws {
        try await controller.setTrimLevel(.medium)
        try await load(speech)
        try await controller.play()
        let out = render()
        XCTAssertTrue(sink.completed)
        let trimmed = sink.lastTrimmed
        // The two silences (1.5 s and 0.8 s) lose all but ~0.2 s each.
        XCTAssertEqual(Double(trimmed), 1_900, accuracy: 120)
        XCTAssertEqual(Double(out.count) / rate * 1000, 5_300 - Double(trimmed), accuracy: 130)
        XCTAssertEqual(sink.positions.last, 5_300, "the position is source time: it ends at the duration")
    }

    func testPositionsAreSourceTimeAndNeverGoBack() async throws {
        try await controller.setTrimLevel(.strong)
        try await load(speech)
        try await controller.play()
        _ = render()
        let positions = sink.positions
        XCTAssertEqual(positions, positions.sorted())
        // A jump over a cut shows as a position step bigger than the 200 ms tick.
        XCTAssertTrue(zip(positions, positions.dropFirst()).contains { $1 - $0 > 400 })
    }

    func testTrimmedIsReportedBeforeThePositionThatIncludesIt() async throws {
        try await controller.setTrimLevel(.medium)
        try await load(speech)
        try await controller.play()
        _ = render()
        var trimmed: Int64 = 0
        var previousPosition: Int64 = 0
        for event in sink.events {
            switch event {
            case .trimmed(let t): trimmed = t
            case .position(let p):
                // A step over a cut is never ahead of the trimmed report.
                if p - previousPosition > 400 { XCTAssertGreaterThan(trimmed, 0, "jump to \(p) before any trimmed report") }
                previousPosition = p
            default: break
            }
        }
        XCTAssertEqual(sink.trimmedReports, sink.trimmedReports.sorted(), "trimmed only grows")
        XCTAssertGreaterThan(sink.trimmedReports.count, 0)
    }

    func testSeekToASourcePositionPlaysFromThere() async throws {
        try await load(speech)
        try await controller.seek(positionMs: 4_300)
        XCTAssertEqual(sink.positions.last, 4_300)
        try await controller.play()
        let out = render()
        XCTAssertEqual(Double(out.count), 1.0 * rate, accuracy: slack)
        XCTAssertEqual(sink.positions.last, 5_300)
    }

    func testSeekIntoAKnownCutLandsAtTheNextKeptFrame() async throws {
        try await controller.setTrimLevel(.medium)
        try await load(speech)
        try await controller.play()
        _ = render()
        // Played through once: the silence from ~1.1 s to ~2.4 s is a known cut.
        try await controller.seek(positionMs: 1_800)
        let landed = sink.positions.last!
        XCTAssertGreaterThan(landed, 2_200)
        XCTAssertLessThan(landed, 2_500)
        // Outside any cut it lands exactly.
        try await controller.seek(positionMs: 500)
        XCTAssertEqual(sink.positions.last, 500)
    }

    func testSeekWhilePlayingKeepsPlaying() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 0.3)
        try await controller.seek(positionMs: 4_000)
        let out = render()
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(Double(out.count), 1.3 * rate, accuracy: 4_096)
    }

    func testSeekPastTheEndCompletes() async throws {
        try await load(speech)
        try await controller.play()
        try await controller.seek(positionMs: 99_000)
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(sink.positions.last, 5_300)
    }

    func testChangingTheTrimLevelWhilePlayingTakesEffectWithoutReloading() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 0.4)
        try await controller.setTrimLevel(.strong)
        let rest = render()
        XCTAssertTrue(sink.completed)
        // The rest (~4.9 s of source) loses its silences.
        XCTAssertLessThan(Double(rest.count), 4.9 * rate - 1.5 * rate)
        XCTAssertGreaterThan(sink.lastTrimmed, 1_500)
        XCTAssertEqual(sink.phases.filter { $0 == .loading }.count, 1, "no reload")
    }

    func testSpeedKeepsPositionsInSourceTime() async throws {
        try await controller.setSpeed(2)
        try await load(speech)
        try await controller.play()
        let out = render()
        XCTAssertTrue(sink.completed)
        // Twice as fast: half the output (time-pitch latency adds a little).
        XCTAssertEqual(Double(out.count), 5.3 * rate / 2, accuracy: 0.5 * rate)
        XCTAssertEqual(sink.positions.last, 5_300)
    }

    func testSpeedSurvivesALoad() async throws {
        try await controller.setSpeed(3)
        try await load(speech)
        try await load(speech)
        try await controller.play()
        let out = render()
        XCTAssertLessThan(Double(out.count), 5.3 * rate / 2)
    }

    func testBoostLiftsAQuietVoiceAndOffBypasses() async throws {
        let quiet = tone(2, amplitude: 0.01)
        try await load(quiet)
        try await controller.play()
        let plain = render()
        XCTAssertEqual(rms(plain[4_000..<24_000]), 0.01 / 2.0.squareRoot(), accuracy: 0.001)

        let again = Recorder()
        let boosted = AudioEngineController(sink: again, offline: true)
        try await boosted.setBoost(true)
        try await boosted.load(path: try write(quiet, name: "q.wav"), startMs: 0)
        try await boosted.play()
        let out = render(boosted, again, seconds: 40)
        XCTAssertGreaterThan(rms(out[8_000..<24_000]), rms(plain[8_000..<24_000]) * 2)
        try await boosted.dispose()
    }

    /// RMS of a 2 s tone played through a fresh controller with `volume` set
    /// before the load (the volume outlives loads); nil leaves it untouched.
    private func toneRms(volume: Double?) async throws -> Double {
        let recorder = Recorder()
        let c = AudioEngineController(sink: recorder, offline: true)
        if let volume { try await c.setVolume(volume) }
        try await c.load(path: try write(tone(2, amplitude: 0.5), name: "v.wav"), startMs: 0)
        try await c.play()
        let out = render(c, recorder)
        try await c.dispose()
        return rms(out[4_000..<24_000])
    }

    func testVolumeScalesTheOutputAndIsClamped() async throws {
        let full = try await toneRms(volume: nil)
        XCTAssertEqual(full, 0.5 / 2.0.squareRoot(), accuracy: 0.01)
        let half = try await toneRms(volume: 0.5)
        XCTAssertEqual(half, full * 0.5, accuracy: full * 0.05)
        let muted = try await toneRms(volume: 0)
        XCTAssertEqual(muted, 0, accuracy: 1e-6)
        // Out of range is clamped to 0...1.
        let over = try await toneRms(volume: 7)
        XCTAssertEqual(over, full, accuracy: full * 0.05)
        let under = try await toneRms(volume: -1)
        XCTAssertEqual(under, 0, accuracy: 1e-6)
    }

    /// Plays a tone, optionally sets `volume` while it plays, then loads and
    /// plays another one; returns the RMS of the first tone before and after
    /// the change, and of the second.
    private func levels(volume: Double?) async throws -> (before: Double, after: Double, reloaded: Double) {
        let recorder = Recorder()
        let c = AudioEngineController(sink: recorder, offline: true)
        try await c.load(path: try write(tone(3, amplitude: 0.5), name: "w1.wav"), startMs: 0)
        try await c.play()
        let before = render(c, recorder, seconds: 0.5)
        if let volume { try await c.setVolume(volume) }
        let after = render(c, recorder, seconds: 1.0)
        try await c.load(path: try write(tone(2, amplitude: 0.5), name: "w2.wav"), startMs: 0)
        try await c.play()
        let reloaded = render(c, recorder, seconds: 1.0)
        try await c.dispose()
        return (rms(before[2_000..<6_000]), rms(after[4_000..<12_000]), rms(reloaded[4_000..<12_000]))
    }

    func testVolumeChangedWhilePlayingTakesEffectAndSurvivesALoad() async throws {
        let plain = try await levels(volume: nil)
        let quiet = try await levels(volume: 0.25)
        XCTAssertEqual(quiet.before, plain.before, accuracy: 0.005)
        XCTAssertEqual(quiet.after, plain.after * 0.25, accuracy: 0.01)
        XCTAssertEqual(quiet.reloaded, plain.reloaded * 0.25, accuracy: 0.01)
    }

    func testPauseStopsAndKeepsThePosition() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        try await controller.pause()
        XCTAssertEqual(sink.phases.last, .paused)
        let at = sink.positions.last!
        XCTAssertGreaterThan(at, 500)
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
        XCTAssertGreaterThanOrEqual(sink.positions.last!, at)
    }

    func testARebuiltGraphPlaysOnAtTheSamePositionAfterAnExplicitPlay() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.5)
        controller.tick()
        let before = sink.positions.last!
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.phases.last, .paused)
        try await controller.play()
        let rest = render()
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(Double(rest.count) / rate * 1000, 5_300 - Double(before), accuracy: 300)
    }

    func testFailures() async throws {
        do {
            _ = try await controller.load(path: dir.appendingPathComponent("none.mp3").path, startMs: 0)
            XCTFail("expected file_not_found")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "file_not_found") }

        let junk = dir.appendingPathComponent("junk.mp3")
        try Data("not audio at all".utf8).write(to: junk)
        do {
            _ = try await controller.load(path: junk.path, startMs: 0)
            XCTFail("expected file_open_failed")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "file_open_failed") }

        do {
            try await controller.play()
            XCTFail("expected no_source")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "no_source") }
        // A failing command throws; it reports nothing as an event.
        XCTAssertTrue(sink.events.isEmpty)
    }

    func testPlayAfterCompletionStartsOver() async throws {
        try await load(tone(1))
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
        try await controller.play()
        XCTAssertEqual(sink.phases.last, .playing)
        XCTAssertEqual(sink.positions.last, 0)
    }

    func testCommandsFailAfterDispose() async throws {
        try await controller.dispose()
        do {
            _ = try await controller.load(path: try write(speech), startMs: 0)
            XCTFail("expected disposed")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "disposed") }
    }

    func testSeekAfterTheTrimLevelDropsAnOldCutIsExact() async throws {
        try await controller.setTrimLevel(.medium)
        try await load(speech)
        try await controller.play()
        _ = render()
        // The silence at ~1.1 s to ~2.4 s was cut under medium; off keeps it all.
        try await controller.setTrimLevel(.off)
        try await controller.seek(positionMs: 1_800)
        XCTAssertEqual(sink.positions.last, 1_800)
    }

    func testSeekWhilePlayingAfterTheTrimLevelDropsAnOldCutIsExact() async throws {
        try await controller.setTrimLevel(.medium)
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 4)
        try await controller.setTrimLevel(.off)
        try await controller.seek(positionMs: 1_800)
        XCTAssertEqual(sink.positions.last, 1_800)
    }

    func testOppositePhaseStereoIsNotCutAsSilence() async throws {
        try await controller.setTrimLevel(.strong)
        let left = tone(3)
        try await controller.load(path: try writeStereo(left, left.map { -$0 }, name: "inv.wav"), startMs: 0)
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(sink.lastTrimmed, 0)
    }

    func testAFailedLoadLeavesNothingLoaded() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 0.5)
        do {
            _ = try await controller.load(path: dir.appendingPathComponent("none.wav").path, startMs: 0)
            XCTFail("expected file_not_found")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "file_not_found") }
        XCTAssertTrue(controller.renderOffline(frames: 1_024).allSatisfy { $0 == 0 }, "the old source is silent")
        do {
            try await controller.play()
            XCTFail("expected no_source")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "no_source") }
    }

    func testAFileThatOpensButCannotBeDecodedFailsTheLoad() async throws {
        // AAC with its audio payload overwritten: the container opens, the decoder fails.
        let url = dir.appendingPathComponent("bad.m4a")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        var settings = format.settings
        settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let n = 44_100 * 3
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buffer.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { buffer.floatChannelData![0][i] = 0.5 * Float(sin(2 * Double.pi * 220 * Double(i) / 44_100)) }
            try file.write(from: buffer)
        }
        var data = try Data(contentsOf: url)
        for i in stride(from: 4_096, to: data.count, by: 1) { data[i] = 0xFF }
        try data.write(to: url)
        do {
            _ = try await controller.load(path: url.path, startMs: 0)
            XCTFail("expected a failed load")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "read_failed") }
        XCTAssertFalse(sink.phases.contains(.error), "a failed load is an error of the command, not an event")
        XCTAssertFalse(sink.phases.contains(.ready))
    }

    // MARK: AVAudioEngine exceptions

    func testAnNSExceptionRaisedWhileConnectingFailsTheLoadInsteadOfCrashing() async throws {
        controller.testFault = {
            NSException(name: .internalInconsistencyException, reason: "required condition is false: format", userInfo: nil).raise()
        }
        do {
            _ = try await controller.load(path: try write(speech), startMs: 0)
            XCTFail("expected a failed load")
        } catch let e as EngineFailure {
            XCTAssertEqual(e.code, "engine_config_failed")
            XCTAssertTrue(e.message.contains("NSInternalInconsistencyException"), e.message)
            XCTAssertTrue(e.message.contains("required condition is false: format"), e.message)
        }
        XCTAssertEqual(sink.phases, [.loading])
        // Nothing stays loaded.
        do {
            try await controller.play()
            XCTFail("expected no_source")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "no_source") }
        // And the engine still loads and plays once the fault is gone.
        controller.testFault = nil
        try await load(tone(1))
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
    }

    // MARK: Unsupported formats

    /// A file of `channels` channels (the engine's effect nodes take 1 or 2).
    private func writeChannels(_ channels: AVAudioChannelCount, name: String) throws -> String {
        let url = dir.appendingPathComponent(name)
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_600)!
        buffer.frameLength = 1_600
        for c in 0..<Int(channels) { for i in 0..<1_600 { buffer.floatChannelData![c][i] = 0.25 } }
        try file.write(from: buffer)
        return url.path
    }

    func testAFileWithMoreThanTwoChannelsFailsTheLoadBeforeTheGraphIsTouched() async throws {
        var touched = false
        controller.testFault = { touched = true }
        do {
            _ = try await controller.load(path: try writeChannels(6, name: "six.caf"), startMs: 0)
            XCTFail("expected a failed load")
        } catch let e as EngineFailure {
            XCTAssertEqual(e.code, "unsupported_format")
            XCTAssertTrue(e.message.contains("6 channels"), e.message)
        }
        XCTAssertFalse(touched)
        XCTAssertEqual(sink.phases, [])
        // A good file still loads afterwards.
        controller.testFault = nil
        try await load(tone(1))
    }

    func testOnlyFloatDeinterleavedMonoOrStereoInSupportedRatesPass() throws {
        func format(_ rate: Double, _ channels: AVAudioChannelCount, _ common: AVAudioCommonFormat = .pcmFormatFloat32, interleaved: Bool = false) -> AVAudioFormat {
            if channels > 2 {
                let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
                return AVAudioFormat(commonFormat: common, sampleRate: rate, interleaved: interleaved, channelLayout: layout)
            }
            return AVAudioFormat(commonFormat: common, sampleRate: rate, channels: channels, interleaved: interleaved)!
        }
        XCTAssertNoThrow(try AudioEngineController.checkSource(format(44_100, 1)))
        XCTAssertNoThrow(try AudioEngineController.checkSource(format(48_000, 2)))
        XCTAssertNoThrow(try AudioEngineController.checkSource(format(8_000, 1)))
        for bad in [format(44_100, 3), format(44_100, 8), format(7_999, 2), format(200_000, 2),
            format(44_100, 2, .pcmFormatInt16), format(44_100, 2, interleaved: true)] {
            XCTAssertThrowsError(try AudioEngineController.checkSource(bad)) {
                XCTAssertEqual(($0 as? EngineFailure)?.code, "unsupported_format")
            }
        }
    }

    func testAnOutputThatIsNotReadyIsRefused() {
        XCTAssertNoThrow(try AudioEngineController.checkOutput(sampleRate: 48_000, channels: 2))
        for (rate, channels) in [(0.0, 2), (48_000.0, 0), (.nan, 2), (.infinity, 2), (-1.0, 2)] {
            XCTAssertThrowsError(try AudioEngineController.checkOutput(sampleRate: rate, channels: AVAudioChannelCount(channels))) {
                XCTAssertEqual(($0 as? EngineFailure)?.code, "output_unavailable")
            }
        }
    }

    func testLoadingASecondFileOfAnotherFormatReconnectsTheGraph() async throws {
        try await load(speech)
        try await controller.play()
        // A stereo file while the engine is running.
        _ = try await controller.load(path: try writeStereo(tone(1), tone(1), name: "s.wav"), startMs: 0)
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
    }

    // MARK: Rollback, reconnect failures, output readiness, volume

    private func raise() {
        NSException(name: .internalInconsistencyException, reason: "injected", userInfo: nil).raise()
    }

    func testAFaultAfterTheNodesWereAttachedRollsTheGraphBack() async throws {
        for attached in 1...3 {
            let events = Recorder()
            let c = AudioEngineController(sink: events, offline: true)
            c.testFaultAfterAttach = { if $0 == attached { self.raise() } }
            do {
                _ = try await c.load(path: try write(speech, name: "r\(attached).wav"), startMs: 0)
                XCTFail("expected a failed load after attach \(attached)")
            } catch let e as EngineFailure { XCTAssertEqual(e.code, "engine_config_failed") }
            XCTAssertFalse(c.graphAttached, "a graph attached \(attached) node(s) deep is not left half-built")
            do {
                try await c.play()
                XCTFail("expected no_source")
            } catch let e as EngineFailure { XCTAssertEqual(e.code, "no_source") }
            c.testFaultAfterAttach = nil
            _ = try await c.load(path: try write(tone(1), name: "ok\(attached).wav"), startMs: 0)
            try await c.play()
            var guardCount = 0
            while !events.completed, guardCount < 100 {
                _ = c.renderOffline(frames: 1_024); c.tick(); c.flush(); guardCount += 1
            }
            XCTAssertTrue(events.completed)
            XCTAssertTrue(c.graphAttached)
            try await c.dispose()
        }
    }

    func testACleanupThatFailsDiscardsTheEngineForAFreshOne() async throws {
        controller.testFaultAfterAttach = { if $0 == 2 { self.raise() } }
        controller.testFaultInRollback = { self.raise() }
        XCTAssertEqual(controller.engineGeneration, 0)
        do {
            _ = try await controller.load(path: try write(speech), startMs: 0)
            XCTFail("expected a failed load")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "engine_config_failed") }
        XCTAssertEqual(controller.engineGeneration, 1, "a fresh engine and nodes")
        controller.testFaultAfterAttach = nil
        controller.testFaultInRollback = nil
        try await load(tone(1))
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
    }

    func testAFreshEngineKeepsTheSpeedBoostAndVolumeChoices() async throws {
        try await controller.setVolume(0.5)
        try await controller.setBoost(true)
        controller.testFault = { self.raise() }
        controller.testFaultInRollback = { self.raise() }
        _ = try? await controller.load(path: try write(speech), startMs: 0)
        XCTAssertEqual(controller.engineGeneration, 1)
        controller.testFault = nil
        controller.testFaultInRollback = nil
        try await load(tone(1))
        try await controller.play()
        XCTAssertEqual(controller.mixerVolume, 0.5)
    }

    func testAFailedSecondLoadLeavesNothingLoadedAndTheNextOneWorks() async throws {
        try await load(speech)
        controller.testFault = { self.raise() }
        do {
            _ = try await controller.load(path: try write(tone(1), name: "b.wav"), startMs: 0)
            XCTFail("expected a failed load")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "engine_config_failed") }
        XCTAssertTrue(controller.renderOffline(frames: 1_024).allSatisfy { $0 == 0 })
        controller.testFault = nil
        try await load(tone(1))
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
    }

    func testReconnectFailureIsReportedAndTheNextLoadCanPlay() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 0.5)
        controller.tick()
        controller.flush()
        let kept = try XCTUnwrap(sink.positions.last)
        let mark = sink.events.count
        controller.testFault = { self.raise() }
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.positions.last, kept, "the position of the failure is the one kept")
        let after = Array(sink.events[mark...])
        let paused = try XCTUnwrap(after.firstIndex(of: .phase(.paused)))
        let failure = try XCTUnwrap(after.firstIndex(of: .failure("engine_reconnect_failed")))
        XCTAssertLessThan(paused, failure, "paused is said before the failure")
        XCTAssertFalse(after.contains(.phase(.playing)))
        // Nothing plays on the broken graph, and nothing resumes.
        do {
            try await controller.play()
            XCTFail("expected a failure")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "engine_config_failed") }
        controller.testFault = nil
        let before = sink.positions.count
        _ = try await controller.load(path: try write(tone(2), name: "t.wav"), startMs: 250)
        XCTAssertEqual(sink.positions[before...].first, 250)
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
    }

    func testAReconnectFailureIsPausedWhicheverNotificationComesFirst() async throws {
        // Configuration change first, the unplug after.
        try await load(speech)
        try await controller.play()
        controller.testFault = { self.raise() }
        controller.simulateConfigurationChange()
        controller.simulateRouteChange(.oldDeviceUnavailable)
        XCTAssertEqual(sink.phases.last, .paused)
        XCTAssertTrue(sink.events.contains(.failure("engine_reconnect_failed")))

        // The unplug first, the configuration change after.
        let other = Recorder()
        let c2 = AudioEngineController(sink: other, offline: true)
        _ = try await c2.load(path: try write(speech, name: "u.wav"), startMs: 0)
        try await c2.play()
        c2.simulateRouteChange(.oldDeviceUnavailable)
        c2.testFault = { self.raise() }
        c2.simulateConfigurationChange()
        XCTAssertEqual(other.phases.last, .paused)
        XCTAssertTrue(other.events.contains(.failure("engine_reconnect_failed")))
        XCTAssertEqual(other.phases.filter { $0 == .playing }.count, 1, "only the explicit play")
        try await c2.dispose()
    }

    func testAnOutputThatIsNotReadyFailsThePlayOnceWithItsCodeAndNeverPlays() async throws {
        var reads = 0
        controller.outputProbe = { reads += 1; return (0, 0) }
        try await load(tone(1))
        XCTAssertEqual(reads, 0, "the load does not look at the output")
        do {
            try await controller.play()
            XCTFail("expected output_unavailable")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "output_unavailable") }
        XCTAssertEqual(reads, 1, "one check, no waiting")
        // A pause after the failed play never leads to playing.
        try await controller.pause()
        XCTAssertFalse(sink.phases.contains(.playing))
        controller.outputProbe = { (48_000, 2) }
        try await controller.play()
        XCTAssertEqual(sink.phases.last, .playing)
    }

    func testPauseQueuedDuringUnavailableOutputCheckDoesNotStartPlayback() async throws {
        var reads = 0
        controller.outputProbe = { [weak controller = controller] in
            reads += 1
            if reads == 1 {
                controller?.pause(completion: { _ in })
                return (0, 0)
            }
            return (48_000, 2)
        }
        try await load(tone(1))
        do {
            try await controller.play()
            XCTFail("expected output_unavailable")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "output_unavailable") }
        controller.flush()
        XCTAssertEqual(reads, 1)
        XCTAssertFalse(sink.phases.contains(.playing))
    }

    func testAConfigurationChangeQueuedForARetiredEngineIsIgnored() async throws {
        try await load(speech)
        try await controller.play()
        controller.testFault = { self.raise() }
        controller.testFaultInRollback = { self.raise() }
        _ = try? await controller.load(path: try write(tone(1), name: "n.wav"), startMs: 0)
        XCTAssertEqual(controller.engineGeneration, 1)
        controller.testFault = nil
        controller.testFaultInRollback = nil
        try await load(speech)
        try await controller.play()
        let mark = sink.events.count
        controller.simulateConfigurationChange(generation: 0)
        XCTAssertEqual(Array(sink.events[mark...]), [], "a stale generation has no effect")
        controller.simulateConfigurationChange(generation: 1)
        XCTAssertEqual(sink.phases.last, .paused, "the current generation is handled")
    }

    func testAnOutputNotReadyAtLoadDoesNotFailTheLoad() async throws {
        controller.outputProbe = { (0, 0) }
        let duration = try await load(tone(1))
        XCTAssertEqual(duration, 1_000)
    }

    func testAVolumeWriteThatKeepsFailingIsReportedAndBlocksThePlay() async throws {
        controller.testVolumeFault = { self.raise() }
        do {
            try await controller.setVolume(0.5)
            XCTFail("expected a failure")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "volume_failed") }
        try await load(tone(1))
        do {
            try await controller.play()
            XCTFail("expected volume_failed")
        } catch let e as EngineFailure { XCTAssertEqual(e.code, "volume_failed") }
        XCTAssertFalse(sink.phases.contains(.playing))
        // Once the mixer takes it, the pending volume is applied before play.
        controller.testVolumeFault = nil
        try await controller.play()
        XCTAssertEqual(controller.mixerVolume, 0.5)
        XCTAssertEqual(sink.phases.last, .playing)
    }

    func testAVolumeWriteThatRaisedOnceIsAppliedWhenTheGraphIsReady() async throws {
        controller.testVolumeFault = { self.raise() }
        _ = try? await controller.setVolume(0.5)
        controller.testVolumeFault = nil
        try await load(tone(1))
        XCTAssertEqual(controller.mixerVolume, 0.5)
    }

    func testASecondLoadAtANonZeroStartAfterAPausedFirstOne() async throws {
        try await load(speech)
        try await controller.play()
        _ = controller.renderOffline(frames: 4_096)
        controller.tick()
        controller.flush()
        try await controller.pause()
        let before = sink.positions.count
        try await load(speech, startMs: 2_000)
        XCTAssertEqual(sink.positions[before...].first, 2_000)
        try await controller.play()
        let out = render()
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(Double(out.count), 3.3 * rate, accuracy: slack)
        XCTAssertEqual(sink.positions.last, 5_300)
    }

    // MARK: Route changes

    func testUnpluggingTheOutputPausesAndAConfigurationChangeNeverResumesIt() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        controller.simulateRouteChange(.oldDeviceUnavailable)
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.phases.last, .paused)
        let out = controller.renderOffline(frames: 4_096)
        XCTAssertTrue(out.allSatisfy { $0 == 0 }, "nothing plays out loud")
        XCTAssertFalse(sink.completed)
    }

    func testARouteChangeNotificationBeforeTheConfigurationChangeEndsPaused() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        controller.simulateRouteChange(.oldDeviceUnavailable)
        XCTAssertEqual(sink.phases.last, .paused)
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.phases.last, .paused)
    }

    func testPlayAfterAnUnplugResumesFromTheSamePosition() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        controller.simulateRouteChange(.oldDeviceUnavailable)
        controller.simulateConfigurationChange()
        let at = sink.positions.last!
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
        XCTAssertGreaterThanOrEqual(sink.positions.filter { $0 >= at }.count, 1)
    }

    // MARK: Default output device (macOS)

    func testADefaultOutputSwitchWithNoConfigurationChangePausesAtThePosition() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        controller.simulateDefaultOutputChange()
        XCTAssertEqual(sink.phases.last, .paused)
        let at = sink.positions.last!
        XCTAssertGreaterThan(at, 0)
        XCTAssertTrue(controller.renderOffline(frames: 4_096).allSatisfy { $0 == 0 })
        // The configuration change that may follow changes nothing.
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.phases.last, .paused)
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
        XCTAssertGreaterThanOrEqual(sink.positions.last!, at)
    }

    func testADefaultOutputSwitchWhilePausedReportsNothing() async throws {
        try await load(speech)
        let before = sink.events
        controller.simulateDefaultOutputChange()
        XCTAssertEqual(sink.events, before)
    }

    /// One output switch on the Mac can fire both the default-output listener
    /// and the configuration change, in either order: only one pause is
    /// reported and nothing resumes until Play.
    func testBothOutputNotificationsReportOnlyOnePauseInEitherOrder() async throws {
        for defaultFirst in [true, false] {
            try await load(speech)
            try await controller.play()
            _ = render(seconds: 1.0)

            if defaultFirst {
                controller.simulateDefaultOutputChange()
            } else {
                controller.simulateConfigurationChange()
            }
            XCTAssertEqual(sink.phases.last, .paused)
            let afterFirst = sink.events

            if defaultFirst {
                controller.simulateConfigurationChange()
            } else {
                controller.simulateDefaultOutputChange()
            }
            XCTAssertEqual(sink.events, afterFirst)
        }
    }

    /// Makes the controller discard its engine (a failed load whose cleanup
    /// fails too), then loads and plays again on the fresh one.
    private func replaceTheEngineAndPlay() async throws {
        controller.testFault = { self.raise() }
        controller.testFaultInRollback = { self.raise() }
        _ = try? await controller.load(path: try write(tone(1), name: "r.wav"), startMs: 0)
        controller.testFault = nil
        controller.testFaultInRollback = nil
        XCTAssertEqual(controller.engineGeneration, 1)
        try await load(speech)
        try await controller.play()
    }

    func testADefaultOutputSwitchAfterTheEngineWasReplacedPausesOnceAtThePosition() async throws {
        try await load(speech)
        try await controller.play()
        try await replaceTheEngineAndPlay()
        _ = render(seconds: 1.0)
        let mark = sink.events.count
        controller.simulateDefaultOutputChange()
        XCTAssertEqual(sink.phases.last, .paused)
        XCTAssertEqual(sink.events[mark...].filter { $0 == .phase(.paused) }.count, 1)
        XCTAssertGreaterThan(sink.positions.last!, 0)
        XCTAssertTrue(controller.renderOffline(frames: 4_096).allSatisfy { $0 == 0 })
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
    }

    func testAFailedReconnectOnADefaultOutputSwitchIsTheSamePausedHandover() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        let kept = try XCTUnwrap(sink.positions.last)
        let mark = sink.events.count
        controller.testFault = { self.raise() }
        controller.simulateDefaultOutputChange()
        let after = Array(sink.events[mark...])
        XCTAssertEqual(sink.positions.last, kept)
        let paused = try XCTUnwrap(after.firstIndex(of: .phase(.paused)))
        let failure = try XCTUnwrap(after.firstIndex(of: .failure("engine_reconnect_failed")))
        XCTAssertLessThan(paused, failure)
        // A second trigger for the same switch reports nothing more.
        let again = sink.events.count
        controller.simulateDefaultOutputChange()
        XCTAssertEqual(sink.events.count, again)
    }

    #if os(macOS)
    func testFailedMacSwitchReportsOnceInEitherNotificationOrder() async throws {
        for defaultFirst in [true, false] {
            let events = Recorder()
            let c = AudioEngineController(sink: events, offline: true)
            _ = try await c.load(path: try write(speech, name: "f\(defaultFirst).wav"), startMs: 200)
            try await c.play()
            let generation = c.engineGeneration
            let mark = events.events.count
            c.testFault = { self.raise() }
            let first = { defaultFirst ? c.simulateDefaultOutputChange() : c.simulateConfigurationChange() }
            let second = { defaultFirst ? c.simulateConfigurationChange() : c.simulateDefaultOutputChange() }
            first()
            XCTAssertEqual(
                Array(events.events[mark...]),
                [.position(200), .phase(.paused), .failure("engine_reconnect_failed")],
                "defaultFirst=\(defaultFirst)")
            XCTAssertEqual(c.engineGeneration, generation)
            let after = events.events.count
            second()
            XCTAssertEqual(events.events.count, after, "no second report, defaultFirst=\(defaultFirst)")
            // Play on the rolled-back graph fails cleanly and reports nothing.
            let quiet = events.events
            do {
                try await c.play()
                XCTFail("Play must not start on the rolled-back graph")
            } catch let error as EngineFailure {
                XCTAssertEqual(error.code, "engine_config_failed")
            }
            second()
            XCTAssertEqual(events.events, quiet, "defaultFirst=\(defaultFirst)")
            // A reload re-arms the pause for the next real switch.
            c.testFault = nil
            _ = try await c.load(path: try write(speech, name: "reload\(defaultFirst).wav"), startMs: 650)
            try await c.play()
            XCTAssertEqual(events.phases.last, .playing)
            let ready = events.events.count
            second()
            XCTAssertEqual(Array(events.events.dropFirst(ready)), [.position(650), .phase(.paused)])
            try await c.dispose()
        }
    }

    func testSecondMacSwitchAfterPlayPausesAgain() async throws {
        try await load(speech, startMs: 200)
        try await controller.play()
        let mark = sink.events.count
        controller.simulateDefaultOutputChange()
        XCTAssertEqual(Array(sink.events[mark...]), [.position(200), .phase(.paused)])
        try await controller.play()
        XCTAssertEqual(sink.phases.last, .playing)
        _ = controller.renderOffline(frames: 4_000)
        controller.tick(); controller.flush()
        controller.simulateDefaultOutputChange()
        XCTAssertEqual(sink.phases.filter { $0 == .paused }.count, 2)
        XCTAssertGreaterThan(sink.positions.last!, 200)
        XCTAssertEqual(sink.phases.last, .paused)
    }

    func testDisposedMacListenerCannotReregisterOrReport() async throws {
        controller.registerDefaultOutputListener()
        try await load(speech)
        try await controller.play()
        controller.registerDefaultOutputListener()
        XCTAssertEqual(controller.defaultOutputRegistrations, 1)
        try await controller.dispose()
        try await controller.dispose()
        controller.registerDefaultOutputListener()
        XCTAssertFalse(controller.defaultOutputListenerActive)
        XCTAssertEqual(controller.defaultOutputRegistrations, 1)
        let mark = sink.events.count
        controller.simulateDefaultOutputChange()
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.events.count, mark)
    }

    func testTheDefaultOutputListenerIsRegisteredOnceAcrossReplaceEngine() async throws {
        XCTAssertFalse(controller.defaultOutputListenerActive, "offline controllers register nothing in init")
        controller.registerDefaultOutputListener()
        XCTAssertEqual(controller.defaultOutputRegistrations, 1)
        try await load(speech)
        try await controller.play()
        try await replaceTheEngineAndPlay()
        controller.registerDefaultOutputListener()
        XCTAssertEqual(controller.defaultOutputRegistrations, 1)
        XCTAssertTrue(controller.defaultOutputListenerActive)
        try await controller.dispose()
        XCTAssertFalse(controller.defaultOutputListenerActive, "removed on dispose")
    }
    #endif

    // MARK: Sleep (macOS)

    func testSleepPausesAtTheSamePositionAndPlayResumesAfterWaking() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        controller.simulateSystemSleep()
        XCTAssertEqual(sink.phases.last, .paused)
        let at = sink.positions.last!
        XCTAssertGreaterThan(at, 0)
        let silent = controller.renderOffline(frames: 4_096)
        XCTAssertTrue(silent.allSatisfy { $0 == 0 }, "nothing plays while asleep")
        // Waking up changes nothing by itself; the app's play resumes.
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.phases.last, .paused)
        try await controller.play()
        _ = render()
        XCTAssertTrue(sink.completed)
        XCTAssertGreaterThanOrEqual(sink.positions.last!, at)
    }

    func testSleepWhilePausedReportsNothing() async throws {
        try await load(speech)
        let before = sink.events
        controller.simulateSystemSleep()
        XCTAssertEqual(sink.events, before)
    }

    func testOnlyAVanishedOutputBlocksResume() {
        XCTAssertFalse(RouteChangeReason.oldDeviceUnavailable.allowsResume)
        XCTAssertTrue(RouteChangeReason.other.allowsResume)
    }

    func testAConfigurationChangeNeverResumesBeforeTheRouteIsKnown() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        // The configuration notification can come first; the reason is not
        // known yet, so the engine rebuilds and stays paused.
        controller.simulateConfigurationChange()
        XCTAssertEqual(sink.phases.last, .paused)
        XCTAssertTrue(controller.renderOffline(frames: 4_096).allSatisfy { $0 == 0 })
        controller.simulateRouteChange(.oldDeviceUnavailable)
        XCTAssertEqual(sink.phases.last, .paused)
        XCTAssertTrue(controller.renderOffline(frames: 4_096).allSatisfy { $0 == 0 })
    }

    func testAConfigurationChangeThenARouteChangeLeavesPausedUntilAnExplicitPlay() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 1.0)
        controller.simulateConfigurationChange()
        controller.simulateRouteChange(.other)
        XCTAssertEqual(sink.phases.last, .paused)
        let at = sink.positions.last!
        try await controller.play()
        XCTAssertEqual(sink.phases.last, .playing)
        _ = render()
        XCTAssertTrue(sink.completed)
        XCTAssertGreaterThanOrEqual(sink.positions.first { $0 >= at } ?? -1, at)
    }

    // MARK: Command order

    func testPlayThenPauseIssuedBackToBackEndsPaused() async throws {
        try await load(speech)
        for _ in 0..<300 {
            let done = expectation(description: "both")
            done.expectedFulfillmentCount = 2
            controller.play { _ in done.fulfill() }
            controller.pause { _ in done.fulfill() }
            await fulfillment(of: [done], timeout: 5)
            XCTAssertEqual(sink.phases.last, .paused)
        }
    }

    // MARK: Failures while scheduling

    func testAScheduleFailureStopsFillingAndReportsOneError() async throws {
        try await load(tone(8))
        controller.failScheduling = true
        try await controller.play()
        controller.flush()
        _ = controller.renderOffline(frames: 1_024)
        controller.tick()
        controller.flush()
        let failures = sink.events.filter { if case .failure = $0 { return true } else { return false } }
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(sink.phases.last, .error)
    }

    // MARK: Seek to the end

    func testSeekToTheEndWhilePausedThenPlayCompletesAtOnceWithoutAStrayFrame() async throws {
        try await load(speech)
        try await controller.seek(positionMs: 99_000)
        XCTAssertEqual(sink.positions.last, 5_300)
        try await controller.play()
        XCTAssertTrue(sink.completed, "completes at once")
        XCTAssertTrue(controller.renderOffline(frames: 2_048).allSatisfy { $0 == 0 })
        XCTAssertEqual(sink.positions.last, 5_300)
    }

    // MARK: Trim accounting across a rebuild

    func testACutCrossedJustBeforeALevelChangeIsStillCredited() async throws {
        try await controller.setTrimLevel(.strong)
        try await load(speech)
        try await controller.play()
        // Past the first silence, with no tick in between to report it.
        for _ in 0..<35 { _ = controller.renderOffline(frames: 1_024) }
        try await controller.setTrimLevel(.off)
        XCTAssertGreaterThan(sink.lastTrimmed, 1_000)
        _ = render()
        XCTAssertGreaterThan(sink.lastTrimmed, 1_000)
    }
}

extension AudioEngineControllerTests {
    func testSeekExactlyToReportedDurationWithPartialMillisecond() async throws {
        let samples = tone(1) + Array(repeating: Float(0.5), count: 15)
        let duration = try await load(samples)
        XCTAssertEqual(duration, 1_000)
        try await controller.seek(positionMs: XCTUnwrap(duration))
        XCTAssertEqual(sink.positions.last, duration)
        XCTAssertFalse(sink.completed, "seeking while paused does not auto-advance")
        try await controller.play()
        XCTAssertTrue(sink.completed, "play at the reported duration must complete immediately")
        XCTAssertTrue(controller.renderOffline(frames: 1_024).allSatisfy { $0 == 0 })
    }

    func testConfigurationBeforeUnplugPausesAndStaysPaused() async throws {
        try await load(speech)
        try await controller.play()
        _ = render(seconds: 0.75)
        controller.simulateConfigurationChange()
        controller.simulateRouteChange(.oldDeviceUnavailable)
        controller.simulateConfigurationChange()
        controller.simulateRouteChange(.other)
        XCTAssertEqual(sink.phases.last, .paused)
        XCTAssertTrue(controller.renderOffline(frames: 1_024).allSatisfy { $0 == 0 })
    }

    func testSeekPlayTrimOffWithBoostEnabled() async throws {
        try await controller.setBoost(true)
        try await controller.setTrimLevel(.strong)
        try await load(tone(1) + gap(3) + tone(1))
        let done = expectation(description: "seek, play and apply trim")
        done.expectedFulfillmentCount = 3
        controller.seek(positionMs: 500) { result in
            XCTAssertNoThrowResult(result)
            done.fulfill()
        }
        controller.play { result in
            XCTAssertNoThrowResult(result)
            done.fulfill()
        }
        controller.setTrimLevel(.off) { result in
            XCTAssertNoThrowResult(result)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(sink.positions.last, 500)
        XCTAssertEqual(sink.phases, [.loading, .ready, .playing])
        let out = render()
        XCTAssertTrue(sink.completed)
        XCTAssertEqual(sink.lastTrimmed, 0)
        XCTAssertGreaterThan(out.count, 4 * 16_000)
        XCTAssertEqual(sink.positions.last, 5_000)
    }
}

private func XCTAssertNoThrowResult(_ result: Result<Void, EngineFailure>) {
    if case .failure(let error) = result { XCTFail("Unexpected command failure: \(error)") }
}

extension AudioEngineControllerTests {
    func testUnplugDoesNotRenderBetweenConfigurationAndRouteNotifications() async throws {
        try await load(tone(4))
        try await controller.play()
        _ = render(seconds: 0.5)
        controller.simulateConfigurationChange()
        let between = controller.renderOffline(frames: 1_024)
        controller.simulateRouteChange(.oldDeviceUnavailable)
        XCTAssertEqual(sink.phases.last, .paused)
        XCTAssertTrue(between.allSatisfy { $0 == 0 }, "unplug must not leak audio onto the new route")
    }
}
