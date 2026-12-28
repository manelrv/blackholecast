import AVFoundation
import BlackholeCastDSP
#if os(macOS)
import AppKit
import CoreAudio
#endif
import BlackholeCastObjC

/// What the engine is doing, as reported to the app.
public enum EnginePhase: Equatable {
    case loading, ready, playing, paused, completed, error
}

/// A command that failed; `code` is the engine error code the app sees.
public struct EngineFailure: LocalizedError, Equatable {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    /// Wrapping code reads `localizedDescription`: it must be the message.
    public var errorDescription: String? { message }
}

/// Where the controller reports to. Called on the controller's queue, so an
/// implementation must hand over to its own thread. Positions and durations
/// are SOURCE time in milliseconds.
public protocol EngineEventSink: AnyObject {
    func phase(_ phase: EnginePhase)
    /// Source position, about 5 times a second while playing.
    func position(ms: Int64)
    func duration(ms: Int64)
    /// Source time removed by trimming since the last load; cumulative. Always
    /// reported before the position that includes it.
    func trimmed(ms: Int64)
    /// A failure while playing (a failing command throws instead).
    func failure(code: String, message: String)
}

/// Why the audio route changed, as far as the engine cares.
public enum RouteChangeReason: Equatable {
    /// The output in use disappeared (headphones unplugged, Bluetooth gone).
    case oldDeviceUnavailable
    /// Anything else (a device appeared, a category change, a call ended...).
    case other

    /// Whether playback may go on: never when the old output is gone, or it
    /// would come out of the speaker.
    public var allowsResume: Bool { self != .oldDeviceUnavailable }
}

/// How the engine is tuned.
enum Tuning {
    /// Output kept scheduled ahead of the playhead; the silence detector runs
    /// at least this far ahead of what is heard.
    static let lookaheadSeconds = 3.0
    /// Source read per analysis step.
    static let chunkSeconds = 0.5
    /// Fade at each cut.
    static let fadeMilliseconds = 5.0
    /// Position reports, 5 per second.
    static let tickMilliseconds = 200
    /// Most chunks one refill reads (a very long silence is read over several
    /// ticks instead of blocking the queue).
    static let maxChunksPerFill = 240
    /// Ticks at the end of the schedule before the episode completes without
    /// a played-back callback (0.6 s: longer than the output latency).
    static let drainTicks = 3
    static let speedRange = 0.5...3.0

    /// Voice boost: `AUDynamicsProcessor` (parameter ids from AudioUnitParameters.h)
    /// followed by its overall gain. Quiet speech is lifted, loud peaks are
    /// compressed above the threshold; off is a bypass of the unit.
    static let boostThresholdDb: Float = -30
    static let boostHeadRoomDb: Float = 12
    static let boostAttackSeconds: Float = 0.005
    static let boostReleaseSeconds: Float = 0.3
    static let boostGainDb: Float = 10
}

/// The audio engine: plays a local file through AVAudioEngine with silence
/// trimming (DSP detector, keep-map and fades from `BlackholeCastDSP`), time
/// stretching without pitch change and voice boost.
///
/// Everything runs on one serial queue. The file is read in chunks that feed
/// a `TrimPlanner`; the runs it releases are read again, faded at the cuts and
/// scheduled on an `AVAudioPlayerNode`, keeping ≥ `Tuning.lookaheadSeconds` of
/// output ahead of the playhead. The playhead (player-node frames) maps back
/// to SOURCE time through the planner's keep-map: positions, the duration and
/// the cumulative trimmed time are source time whatever the speed or cuts.
///
/// It never touches the audio session (the app sets its category) nor the
/// now playing info. A route change (`AVAudioEngineConfigurationChange`)
/// rebuilds the schedule at the same source position and goes on.
///
/// macOS has no `AVAudioSession`: the output device the system default points
/// at is followed by the engine, and a change of it (headphones plugged or
/// unplugged, AirPlay, a display with speakers) is observed two ways: the
/// configuration change (the SDK only guarantees it for a change of channel
/// count or sample rate) and a listener on the system's default output device
/// property, which covers every switch. Either one pauses at the same source
/// position and waits for Play (the old output cannot be told apart from a
/// new one). Going to sleep pauses too, so waking up never starts audio by
/// itself.
public final class AudioEngineController: @unchecked Sendable {
    public typealias Completion<T> = (Result<T, EngineFailure>) -> Void

    private let queue = DispatchQueue(label: "com.blackholecast.audio-engine")
    // The engine and its nodes: replaced together by `replaceEngine` when a
    // failed graph change cannot be cleaned up.
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var timePitch = AVAudioUnitTimePitch()
    private var dynamics = AudioEngineController.makeDynamics()
    /// How many engines were built (tests).
    private(set) var engineGeneration = 0
    private var sink: EngineEventSink?
    private let offline: Bool
    private var offlineEnabled = false
    /// Whether all three nodes are attached to the current engine.
    var graphAttached: Bool { [player, timePitch, dynamics].allSatisfy { engine.attachedNodes.contains($0) } }
    /// The nodes are attached and connected for the loaded source. False
    /// after a failed graph change that was rolled back.
    private var graphReady = false
    /// A volume write that raised: applied again before the next play.
    private var volumePending = false
    private var configObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    #if os(macOS)
    private var outputListener: AudioObjectPropertyListenerBlock?
    private static var defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    #endif
    private var timer: DispatchSourceTimer?
    private var disposed = false

    // The loaded source.
    private var reader: AVAudioFile?
    private var playback: AVAudioFile?
    private var format: AVAudioFormat?
    private var sampleRate = 44_100
    private var totalFrames: Int64 = 0

    // Settings; they outlive loads.
    private var trim: TrimLevel = .off
    private var speed = 1.0
    private var boost = false
    private var volume: Float = 1

    // The current epoch: one analysis/schedule run from `planner.origin`. A
    // seek, a trim change or a route change starts a new one.
    private var planner: TrimPlanner?
    private var epoch = 0
    private var scheduledFrames: Int64 = 0
    private var playedFrames: Int64 = 0
    private var pendingBuffers = 0
    private var reachedEnd = false
    /// Ticks in a row with everything scheduled already played.
    private var drainedTicks = 0
    private var wantsPlay = false
    /// A failure stopped the current epoch.
    private var failed = false
    private var completed = false
    private var cutIndex = CutIndex()
    /// The trim level the current planner runs under; its cuts only count for
    /// the index while that is still the level in force.
    private var plannerTrim: TrimLevel = .off
    /// Set while a load runs: a failure then fails the load, not the playback.
    private var loadFailure: EngineFailure?
    private var loading = false
    /// Trimmed frames of the epochs before the current one.
    private var trimmedBase: Int64 = 0
    private var trimmedReported: Int64 = 0

    /// - Parameter offline: render manually (tests): no hardware, no timer;
    ///   `renderOffline` and `tick` drive time.
    public init(sink: EngineEventSink, offline: Bool = false) {
        self.sink = sink
        self.offline = offline
        configureNodes()
        if !offline {
            observeEngine()
            #if os(iOS)
            routeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
            ) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                let reason: RouteChangeReason =
                    raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ? .oldDeviceUnavailable : .other
                self?.queue.async { self?.handleRouteChange(reason) }
            }
            #endif
            #if os(macOS)
            sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification, object: nil, queue: nil
            ) { [weak self] _ in
                self?.queue.async { self?.handleSystemSleep() }
            }
            registerDefaultOutputListener()
            #endif
        }
    }

    #if os(macOS)
    /// How many times the default-output listener was registered with the
    /// system (tests: it must stay one for the life of the controller).
    private(set) var defaultOutputRegistrations = 0
    var defaultOutputListenerActive: Bool { queue.sync { outputListener != nil } }

    /// Listens to the system's default output device for the life of the
    /// controller: registered once here in `init` (never by `replaceEngine`,
    /// which only rebinds the engine's own observer) and removed in
    /// `disposeLocked`. The block runs on the controller's queue, so the
    /// handler acts on whatever engine is current. A second call does nothing.
    func registerDefaultOutputListener() {
        guard outputListener == nil, !disposed else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDefaultOutputChange()
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutputAddress, queue, listener
        ) == noErr {
            outputListener = listener
            defaultOutputRegistrations += 1
        }
    }
    #endif

    private static func makeDynamics() -> AVAudioUnitEffect {
        AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0))
    }

    /// The nodes' settings: the voice-boost unit's parameters, and the live
    /// speed and boost choices (a fresh node starts from them).
    private func configureNodes() {
        let unit = dynamics.audioUnit
        func set(_ id: Int, _ value: Float) {
            AudioUnitSetParameter(unit, AudioUnitParameterID(id), kAudioUnitScope_Global, 0, value, 0)
        }
        set(Int(kDynamicsProcessorParam_Threshold), Tuning.boostThresholdDb)
        set(Int(kDynamicsProcessorParam_HeadRoom), Tuning.boostHeadRoomDb)
        set(Int(kDynamicsProcessorParam_AttackTime), Tuning.boostAttackSeconds)
        set(Int(kDynamicsProcessorParam_ReleaseTime), Tuning.boostReleaseSeconds)
        set(Int(kDynamicsProcessorParam_OverallGain), Tuning.boostGainDb)
        dynamics.bypass = !boost
        timePitch.rate = Float(speed)
        timePitch.bypass = speed == 1
    }

    private func observeEngine() {
        if let observer = configObserver { NotificationCenter.default.removeObserver(observer) }
        // A callback already queued when the engine is replaced must not act
        // on the new one: it carries the generation it was registered for.
        let generation = engineGeneration
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.queue.async { self?.handleConfigurationChange(generation: generation) }
        }
    }

    /// Discards the engine and its nodes (a failed graph change left them in
    /// an unknown state) and builds new ones. The graph is wired again on the
    /// next load.
    private func replaceEngine() {
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        timePitch = AVAudioUnitTimePitch()
        dynamics = Self.makeDynamics()
        engineGeneration += 1
        offlineEnabled = false
        graphReady = false
        // A fresh mixer starts at full volume.
        volumePending = volume != 1
        configureNodes()
        if !offline { observeEngine() }
    }

    // MARK: Commands

    // Every command is put on the serial queue SYNCHRONOUSLY, in the order the
    // caller makes them, and answers through `completion` (called on the
    // queue). The plugin adapter calls the completion-style methods straight
    // from the platform thread, so a pause can never overtake the play before
    // it. The `async` variants below are the same commands for callers that
    // do not care about arrival order (tests, one-off use).

    /// Opens the local file, positioned at `startMs`, paused. Completes with
    /// the source duration in ms.
    public func load(path: String, startMs: Int64, completion: @escaping Completion<Int64?>) {
        submit({ try self.loadLocked(path: path, startMs: startMs) }, completion)
    }

    public func play(completion: @escaping Completion<Void>) {
        submit({ try self.playLocked() }, completion)
    }

    public func pause(completion: @escaping Completion<Void>) {
        submit({ self.pauseLocked() }, completion)
    }

    /// Completes when the engine is at the new position.
    public func seek(positionMs: Int64, completion: @escaping Completion<Void>) {
        submit({ try self.seekLocked(positionMs: positionMs) }, completion)
    }

    public func setSpeed(_ value: Double, completion: @escaping Completion<Void>) {
        submitIgnoringDisposal({
            self.speed = min(max(value, Tuning.speedRange.lowerBound), Tuning.speedRange.upperBound)
            self.timePitch.rate = Float(self.speed)
            // At normal speed the unit is skipped: no processing, no artefacts.
            self.timePitch.bypass = self.speed == 1
        }, completion)
    }

    /// Changes the trim level live; the lookahead is rebuilt from the current
    /// source position (what was scheduled under the old level is dropped).
    public func setTrimLevel(_ level: TrimLevel, completion: @escaping Completion<Void>) {
        submit({ try self.setTrimLevelLocked(level) }, completion)
    }

    public func setBoost(_ enabled: Bool, completion: @escaping Completion<Void>) {
        submitIgnoringDisposal({
            self.boost = enabled
            self.dynamics.bypass = !enabled
        }, completion)
    }

    /// Output volume, `0...1` (clamped), applied at the final mixer so it
    /// follows whatever plays and outlives loads. The app drives a fade with
    /// repeated calls.
    ///
    /// A write the mixer refuses fails the command (the app retries), and the
    /// volume stays pending: it is written again when the graph is built, and
    /// play fails while it is still unapplied.
    public func setVolume(_ value: Double, completion: @escaping Completion<Void>) {
        queue.async {
            guard !self.disposed else { return completion(.success(())) }
            self.volume = Float(min(max(value.isFinite ? value : 1, 0), 1))
            if self.applyVolume() {
                completion(.success(()))
            } else {
                completion(.failure(EngineFailure("volume_failed", "The volume could not be applied.")))
            }
        }
    }

    /// Writes the requested volume to the mixer. The first use of the main
    /// mixer wires it to the output, which can raise: the request then stays
    /// pending and is written again when the graph is built and before play.
    @discardableResult
    private func applyVolume() -> Bool {
        do {
            try guarded("volume") {
                testVolumeFault?()
                engine.mainMixerNode.outputVolume = volume
            }
            volumePending = false
        } catch {
            volumePending = true
        }
        return !volumePending
    }

    /// Stops everything and frees the engine; later commands fail.
    public func dispose(completion: @escaping Completion<Void>) {
        submitIgnoringDisposal({ self.disposeLocked() }, completion)
    }

    public func load(path: String, startMs: Int64) async throws -> Int64? {
        try await wait { load(path: path, startMs: startMs, completion: $0) }
    }

    public func play() async throws { try await wait { play(completion: $0) } }

    public func pause() async throws { try await wait { pause(completion: $0) } }

    public func seek(positionMs: Int64) async throws {
        try await wait { seek(positionMs: positionMs, completion: $0) }
    }

    public func setSpeed(_ value: Double) async throws { try await wait { setSpeed(value, completion: $0) } }

    public func setTrimLevel(_ level: TrimLevel) async throws {
        try await wait { setTrimLevel(level, completion: $0) }
    }

    public func setBoost(_ enabled: Bool) async throws { try await wait { setBoost(enabled, completion: $0) } }

    public func setVolume(_ value: Double) async throws { try await wait { setVolume(value, completion: $0) } }

    public func dispose() async throws { try await wait { dispose(completion: $0) } }

    private func wait<T>(_ start: (@escaping Completion<T>) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            start { continuation.resume(with: $0) }
        }
    }

    private func submit<T>(_ work: @escaping () throws -> T, _ completion: @escaping Completion<T>) {
        queue.async {
            do {
                if self.disposed { throw EngineFailure("disposed", "The audio engine was disposed.") }
                completion(.success(try work()))
            } catch let failure as EngineFailure {
                completion(.failure(failure))
            } catch {
                completion(.failure(EngineFailure("engine_error", error.localizedDescription)))
            }
        }
    }

    private func submitIgnoringDisposal(_ work: @escaping () -> Void, _ completion: @escaping Completion<Void>) {
        queue.async {
            if !self.disposed { work() }
            completion(.success(()))
        }
    }

    // MARK: Load, play, pause, seek

    /// Drops the loaded source: what was scheduled stops, nothing is loaded.
    private func clearSource() {
        silence()
        reader = nil
        playback = nil
        planner = nil
        completed = false
        cutIndex.removeAll()
    }

    private func loadLocked(path: String, startMs: Int64) throws -> Int64? {
        // A failed load leaves nothing loaded, never the previous source.
        clearSource()
        guard FileManager.default.fileExists(atPath: path) else {
            throw EngineFailure("file_not_found", "No file at the given path.")
        }
        let url = URL(fileURLWithPath: path)
        let newReader: AVAudioFile
        let newPlayback: AVAudioFile
        do {
            newReader = try AVAudioFile(forReading: url)
            newPlayback = try AVAudioFile(forReading: url)
        } catch {
            throw EngineFailure("file_open_failed", error.localizedDescription)
        }
        guard newReader.length > 0 else { throw EngineFailure("file_empty", "The file has no audio.") }
        try Self.checkSource(newReader.processingFormat)

        trimmedBase = 0
        trimmedReported = 0
        cutIndex.removeAll()
        wantsPlay = false
        completed = false
        sink?.phase(.loading)
        // The new file handles are installed only once the graph is wired: a
        // failed load leaves no source and no half-built graph.
        do {
            try connectGraph(newReader.processingFormat)
        } catch {
            rollBackGraph()
            // Keep a typed failure; an exception caught from AVAudioEngine is
            // the app's "engine could not be configured".
            if let failure = error as? EngineFailure, failure.code != "engine_exception" { throw failure }
            throw EngineFailure("engine_config_failed", error.localizedDescription)
        }
        reader = newReader
        playback = newPlayback
        format = newReader.processingFormat
        sampleRate = Int(newReader.processingFormat.sampleRate)
        totalFrames = newReader.length
        let start = min(max(startMs * Int64(sampleRate) / 1000, 0), totalFrames - 1)
        loadFailure = nil
        loading = true
        beginEpoch(at: start)
        loading = false
        if let failure = loadFailure {
            loadFailure = nil
            clearSource()
            throw failure
        }
        let duration = milliseconds(totalFrames)
        sink?.duration(ms: duration)
        sink?.position(ms: milliseconds(start))
        sink?.phase(.ready)
        return duration
    }

    private func playLocked() throws {
        guard reader != nil, planner != nil else { throw EngineFailure("no_source", "Nothing is loaded.") }
        if completed {
            completed = false
            restart(at: 0, resume: false)
            sink?.position(ms: 0)
        }
        guard graphReady else { throw EngineFailure("engine_config_failed", "The audio graph is not ready.") }
        wantsPlay = true
        do {
            // The app has activated the audio session by now: this is the
            // moment the output must read as a real format.
            try checkOutputNow()
            if volumePending, !applyVolume() {
                throw EngineFailure("volume_failed", "The volume could not be applied.")
            }
            try startEngine()
            try guarded("play") { player.play() }
        } catch {
            wantsPlay = false
            // Typed failures keep their code (output_unavailable,
            // engine_exception); anything else is a start failure.
            if let failure = error as? EngineFailure { throw failure }
            throw EngineFailure("engine_start_failed", error.localizedDescription)
        }
        startTimer()
        sink?.phase(.playing)
        completeIfDone()
    }

    private func pauseLocked() {
        guard reader != nil, !completed else { return }
        if wantsPlay { publish() }
        wantsPlay = false
        stopTimer()
        player.pause()
        if engine.isRunning { engine.pause() }
        sink?.phase(.paused)
    }

    private func seekLocked(positionMs: Int64) throws {
        guard reader != nil, planner != nil else { throw EngineFailure("no_source", "Nothing is loaded.") }
        recordCuts()
        // Into a known cut: the next kept frame.
        // At or past the reported duration (whole ms, rounded down) the target
        // is the end, even when the last partial millisecond holds frames.
        let wanted = positionMs >= milliseconds(totalFrames)
            ? totalFrames
            : min(max(positionMs * Int64(sampleRate) / 1000, 0), totalFrames)
        let frame = cutIndex.resolve(wanted)
        if frame >= totalFrames {
            // Past the end: the episode ends here.
            let wasPlaying = wantsPlay
            completed = false
            // Rebuilt at the very end: nothing left to schedule, so a play
            // from here completes at once without a stray frame.
            restart(at: totalFrames, resume: false)
            if wasPlaying {
                finishPlayback()
            } else {
                sink?.position(ms: milliseconds(totalFrames))
            }
            return
        }
        completed = false
        restart(at: frame, resume: wantsPlay)
        sink?.position(ms: milliseconds(frame))
    }

    private func setTrimLevelLocked(_ level: TrimLevel) throws {
        guard level != trim else { return }
        trim = level
        // Cuts found under the old level mean nothing under the new one.
        cutIndex.removeAll()
        guard reader != nil, planner != nil, !completed else { return }
        if wantsPlay { updatePlayed() }
        restart(at: currentSourceFrame(), resume: wantsPlay)
    }

    private func disposeLocked() {
        disposed = true
        silence()
        if let observer = configObserver { NotificationCenter.default.removeObserver(observer) }
        configObserver = nil
        if let observer = routeObserver { NotificationCenter.default.removeObserver(observer) }
        routeObserver = nil
        #if os(macOS)
        if let observer = sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        #endif
        sleepObserver = nil
        #if os(macOS)
        if let listener = outputListener {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutputAddress, queue, listener)
        }
        outputListener = nil
        #endif
        reader = nil
        playback = nil
        planner = nil
        sink = nil
    }

    /// The system changed the audio configuration (a route change: headphones,
    /// Bluetooth, a call ended): it has stopped the engine. Rebuild the graph
    /// and the schedule at the source position reached, and stay paused.
    ///
    /// Never resumes: this notification can arrive before the route-change
    /// one that says why, so resuming here could put audio on the speaker
    /// right after an unplug. An explicit `play` (the app, or the user)
    /// resumes.
    func handleConfigurationChange(generation: Int? = nil) {
        if let generation, generation != engineGeneration { return }
        guard !disposed, reader != nil, planner != nil, !completed else { return }
        #if os(macOS)
        // One device switch can arrive as the default-output event and as the
        // configuration change, in either order. A graph already rolled back
        // after a reported reconnect failure, with nothing playing, was handed
        // over paused: the second trigger has nothing left to pause and must
        // not report it again. A load or a successful rebuild makes the graph
        // ready again, so a later real switch is handled.
        if failed, !graphReady, !wantsPlay { return }
        #endif
        let wasPlaying = wantsPlay
        if wasPlaying { updatePlayed() }
        let frame = currentSourceFrame()
        wantsPlay = false
        stopTimer()
        if let format {
            // `connectGraph` stops and resets the engine inside its guard.
            _ = try? guarded("pause") { player.pause() }
            do {
                try connectGraph(format)
            } catch {
                // The rebuilt graph cannot be used: keep where playback was and
                // say it is PAUSED before saying why, whatever the order of the
                // route notifications (the app moves the episode to the
                // standard engine paused: after an unplug it must not start on
                // the speaker).
                rollBackGraph()
                failed = true
                sink?.position(ms: milliseconds(frame))
                sink?.phase(.paused)
                sink?.failure(code: "engine_reconnect_failed", message: error.localizedDescription)
                return
            }
        }
        restart(at: frame, resume: false)
        if wasPlaying {
            sink?.position(ms: milliseconds(frame))
            sink?.phase(.paused)
        }
    }

    /// The route changed. When the output in use disappeared, playback stops
    /// at once, and nothing resumes it until the app asks to play again (a
    /// configuration change never resumes either).
    func handleRouteChange(_ reason: RouteChangeReason) {
        guard !disposed, !reason.allowsResume else { return }
        if wantsPlay { pauseLocked() }
    }

    /// The system's default output device changed (macOS only), whether or not
    /// the engine got a configuration change for it: the same outcome as one,
    /// paused at the same source position until Play. Runs on the queue.
    func handleDefaultOutputChange() {
        handleConfigurationChange()
    }

    /// The Mac is going to sleep (macOS only; nothing posts it on iOS): pause
    /// where playback is, so the output hardware coming back at wake-up finds
    /// a paused player and an explicit `play` resumes it.
    func handleSystemSleep() {
        guard !disposed else { return }
        if wantsPlay { pauseLocked() }
    }

    // MARK: Epochs and scheduling

    /// Starts a new analysis and schedule at source frame `frame`, dropping
    /// what the previous one scheduled. Keeps playing when `resume`.
    private func restart(at frame: Int64, resume: Bool) {
        recordCuts()
        // What the old epoch trimmed up to the playhead counts, reported or
        // not yet; the new epoch starts counting from there.
        creditTrimmedAtPlayhead()
        trimmedBase = trimmedReported
        stopTimer()
        beginEpoch(at: frame)
        guard resume, !failed else { return }
        wantsPlay = true
        do {
            try startEngine()
            try guarded("play") { player.play() }
        } catch {
            fail(code: "engine_start_failed", message: error.localizedDescription)
            return
        }
        startTimer()
    }

    /// Remembers the cuts the current planner found, unless they were found
    /// under a level that is no longer in force.
    private func recordCuts() {
        if let planner, plannerTrim == trim { cutIndex.add(planner.cuts) }
    }

    private func beginEpoch(at frame: Int64) {
        epoch += 1
        failed = false
        plannerTrim = trim
        player.stop()
        scheduledFrames = 0
        playedFrames = 0
        pendingBuffers = 0
        reachedEnd = false
        drainedTicks = 0
        reader?.framePosition = frame
        planner = TrimPlanner(
            sampleRate: sampleRate, parameters: trim.parameters, origin: frame,
            fadeFrames: Fade.frames(sampleRate: sampleRate, milliseconds: Tuning.fadeMilliseconds))
        fill()
    }

    /// Reads and analyses the source until `lookaheadSeconds` of output are
    /// scheduled ahead of the playhead (or the end is reached).
    private func fill() {
        guard let planner, let reader, let format, !completed, graphReady else { return }
        let ahead = Int64(Tuning.lookaheadSeconds * Double(sampleRate))
        let chunk = AVAudioFrameCount(max(Tuning.chunkSeconds * Double(sampleRate), 1))
        var chunks = 0
        while !reachedEnd, scheduledFrames - playedFrames < ahead, chunks < Tuning.maxChunksPerFill {
            chunks += 1
            if reader.framePosition >= totalFrames {
                reachedEnd = true
                if !schedule(planner.finish()) { return }
                break
            }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
                fail(code: "out_of_memory", message: "Could not allocate an audio buffer.")
                return
            }
            do {
                try reader.read(into: buffer, frameCount: chunk)
            } catch {
                fail(code: "read_failed", message: error.localizedDescription)
                return
            }
            if buffer.frameLength == 0 {
                reachedEnd = true
                if !schedule(planner.finish()) { return }
                break
            }
            // A failed schedule has been reported: stop reading.
            if !schedule(planner.process(Self.mono(buffer))) { return }
        }
        completeIfDone()
    }

    /// Reads each run again from the file, fades its cut edges and schedules
    /// it on the player node.
    /// Returns false after reporting a failure.
    private func schedule(_ runs: [PlayRun]) -> Bool {
        guard let playback, let format else { return true }
        let token = epoch
        let fadeFrames = Fade.frames(sampleRate: sampleRate, milliseconds: Tuning.fadeMilliseconds)
        for run in runs {
            let count = AVAudioFrameCount(run.source.count)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
                fail(code: "out_of_memory", message: "Could not allocate an audio buffer.")
                return false
            }
            do {
                if failScheduling { throw EngineFailure("read_failed", "injected") }
                playback.framePosition = run.source.lowerBound
                try playback.read(into: buffer, frameCount: count)
            } catch {
                fail(code: "read_failed", message: error.localizedDescription)
                return false
            }
            guard buffer.frameLength > 0 else { continue }
            if run.fadeIn || run.fadeOut, let data = buffer.floatChannelData {
                let n = Int(buffer.frameLength)
                for channel in 0..<Int(format.channelCount) {
                    var samples = Array(UnsafeBufferPointer(start: data[channel], count: n))
                    Fade.apply(to: &samples, fadeIn: run.fadeIn, fadeOut: run.fadeOut, fadeFrames: fadeFrames)
                    samples.withUnsafeBufferPointer { data[channel].update(from: $0.baseAddress!, count: n) }
                }
            }
            do {
                try guarded("schedule") {
                    player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                        self?.queue.async {
                            guard let self, self.epoch == token else { return }
                            self.pendingBuffers -= 1
                            self.completeIfDone()
                        }
                    }
                }
            } catch {
                fail(code: "engine_error", message: error.localizedDescription)
                return false
            }
            scheduledFrames += Int64(buffer.frameLength)
            pendingBuffers += 1
        }
        return true
    }

    private func completeIfDone() {
        if reachedEnd, pendingBuffers == 0, wantsPlay, !completed { finishPlayback() }
    }

    private func finishPlayback() {
        completed = true
        wantsPlay = false
        stopTimer()
        if let planner {
            let total = trimmedBase + planner.trimmedFrames
            reportTrimmed(total)
        }
        sink?.position(ms: milliseconds(totalFrames))
        sink?.phase(.completed)
        player.stop()
        if engine.isRunning { engine.pause() }
    }

    // MARK: Position

    /// Takes the playhead from the player node.
    private func updatePlayed() {
        guard let nodeTime = player.lastRenderTime,
            nodeTime.isSampleTimeValid || nodeTime.isHostTimeValid,
            let time = player.playerTime(forNodeTime: nodeTime), time.isSampleTimeValid
        else { return }
        playedFrames = max(playedFrames, time.sampleTime)
    }

    /// The source frame at the playhead.
    private func currentSourceFrame() -> Int64 {
        guard let planner else { return 0 }
        return min(planner.sourceFrame(forOutput: playedFrames), totalFrames)
    }

    private func reportTrimmed(_ frames: Int64) {
        guard frames > trimmedReported else { return }
        trimmedReported = frames
        sink?.trimmed(ms: milliseconds(frames))
    }

    /// Reports the trimmed time the playhead has passed in the current epoch.
    private func creditTrimmedAtPlayhead() {
        guard let planner else { return }
        updatePlayed()
        reportTrimmed(trimmedBase + planner.trimmedFrames(beforeSource: currentSourceFrame()))
    }

    /// Reports trimmed time, then the position that includes it.
    private func publish() {
        guard let planner else { return }
        updatePlayed()
        let source = currentSourceFrame()
        reportTrimmed(trimmedBase + planner.trimmedFrames(beforeSource: source))
        sink?.position(ms: milliseconds(source))
    }

    /// One 5 Hz step: report, then refill the lookahead.
    func tick() {
        queue.sync { tickLocked() }
    }

    private func tickLocked() {
        guard !disposed, reader != nil, planner != nil, !completed else { return }
        publish()
        fill()
        // The played-back callbacks normally end the episode (they account
        // for the output latency). If one is lost, the episode still ends
        // once the playhead has stayed at the end for `Tuning.drainTicks`.
        if reachedEnd, playedFrames >= scheduledFrames, wantsPlay, !completed {
            drainedTicks += 1
            if drainedTicks >= Tuning.drainTicks { finishPlayback() }
        } else {
            drainedTicks = 0
        }
    }

    private func fail(code: String, message: String) {
        failed = true
        if loading {
            loadFailure = EngineFailure(code, message)
            return
        }
        wantsPlay = false
        stopTimer()
        _ = try? guarded("pause") { player.pause() }
        sink?.failure(code: code, message: message)
        sink?.phase(.error)
    }

    // MARK: Engine plumbing

    /// Runs `body`, which calls AVAudioEngine API that can raise an
    /// NSException (Swift cannot catch it: the app would abort). A raise
    /// becomes an `EngineFailure("engine_exception", ...)`; a Swift error
    /// thrown by `body` passes through unchanged.
    private func guarded<T>(_ what: String, _ body: () throws -> T) throws -> T {
        var result: Result<T, Error>?
        do {
            try BHCExceptionCatcher.perform { result = Result { try body() } }
        } catch {
            throw EngineFailure("engine_exception", "\(what): \(error.localizedDescription)")
        }
        return try result!.get()
    }

    /// The formats the effect nodes are connected with: float, deinterleaved,
    /// mono or stereo, at a sample rate the time-pitch unit supports. Anything
    /// else (a 5.1 file, a corrupt header) is refused here, before AVAudioEngine
    /// is given a format it may answer with an exception; the app then plays
    /// the episode on the standard engine.
    static func checkSource(_ format: AVAudioFormat) throws {
        let rates = 8_000.0...192_000.0
        guard format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
            (1...2).contains(format.channelCount), rates.contains(format.sampleRate)
        else {
            throw EngineFailure(
                "unsupported_format",
                "Unsupported audio format: \(format.channelCount) channels at \(format.sampleRate) Hz.")
        }
    }

    /// The output must have a usable format when playback starts: with the
    /// audio session inactive or a route change in progress it can read as
    /// 0 Hz / 0 channels, and starting then fails.
    static func checkOutput(sampleRate: Double, channels: AVAudioChannelCount) throws {
        guard sampleRate.isFinite, sampleRate > 0, channels > 0 else {
            throw EngineFailure("output_unavailable", "The audio output is not ready: \(channels) channels at \(sampleRate) Hz.")
        }
    }

    /// Checks the output once, at play (the app has activated the session by
    /// then). Never waits and never activates anything: a route that is not
    /// ready fails the play, and the app plays on the standard engine.
    private func checkOutputNow() throws {
        guard !offline || outputProbe != nil else { return }
        let (rate, channels): (Double, AVAudioChannelCount) = try guarded("output") {
            if let probe = outputProbe { return probe() }
            let f = engine.outputNode.outputFormat(forBus: 0)
            return (f.sampleRate, f.channelCount)
        }
        try Self.checkOutput(sampleRate: rate, channels: channels)
    }

    private func connectGraph(_ format: AVAudioFormat) throws {
        try Self.checkSource(format)
        graphReady = false
        try guarded("connect") {
            testFault?()
            // Connections change on a stopped engine only (a paused engine
            // keeps its prepared resources, so stop it whatever it says):
            // AVAudioEngine re-initialises the whole graph on every connect
            // and raises if any part of it fails.
            engine.stop()
            engine.reset()
            if offline && !offlineEnabled {
                try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
                offlineEnabled = true
            }
            for (index, node) in [player, timePitch, dynamics].enumerated()
            where !engine.attachedNodes.contains(node) {
                engine.attach(node)
                testFaultAfterAttach?(index + 1)
            }
            engine.connect(player, to: timePitch, format: format)
            engine.connect(timePitch, to: dynamics, format: format)
            engine.connect(dynamics, to: engine.mainMixerNode, format: format)
        }
        graphReady = true
        if volumePending { applyVolume() }
    }

    /// After a failed graph change: nothing scheduled counts any more, the
    /// engine is stopped and every node still attached is detached, one guarded
    /// step at a time. When that cannot establish a clean graph the engine and
    /// its nodes are discarded for new ones, so the next load never builds on
    /// a half-modified graph.
    private func rollBackGraph() {
        graphReady = false
        stopTimer()
        epoch += 1
        wantsPlay = false
        var clean = true
        func step(_ what: String, _ body: () -> Void) {
            do { try guarded(what, body) } catch { clean = false }
        }
        step("stop player") { player.stop() }
        step("stop engine") {
            testFaultInRollback?()
            engine.stop()
        }
        for node in [player, timePitch, dynamics] where engine.attachedNodes.contains(node) {
            step("detach") { engine.detach(node) }
        }
        if !clean || [player, timePitch, dynamics].contains(where: { engine.attachedNodes.contains($0) }) {
            replaceEngine()
        }
    }

    private func startEngine() throws {
        if !engine.isRunning {
            try guarded("start") {
                engine.prepare()
                try engine.start()
            }
        }
    }

    /// Everything stops: timer, player, engine. The loaded file stays.
    private func silence() {
        stopTimer()
        epoch += 1
        wantsPlay = false
        player.stop()
        if engine.isRunning { engine.stop() }
    }

    private func startTimer() {
        guard !offline, timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(Tuning.tickMilliseconds), repeating: .milliseconds(Tuning.tickMilliseconds))
        t.setEventHandler { [weak self] in self?.tickLocked() }
        t.resume()
        timer = t
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func milliseconds(_ frames: Int64) -> Int64 {
        frames * 1000 / Int64(sampleRate)
    }

    /// Level signal of a deinterleaved float buffer, for the silence detector:
    /// per frame, the RMS over the channels. Signed samples are never summed,
    /// so opposite-phase channels do not cancel into silence.
    static func mono(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let n = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard n > 0, channels > 0, let data = buffer.floatChannelData else { return [] }
        if channels == 1 { return Array(UnsafeBufferPointer(start: data[0], count: n)) }
        var out = [Float](repeating: 0, count: n)
        for c in 0..<channels {
            let p = data[c]
            for i in 0..<n { out[i] += p[i] * p[i] }
        }
        let scale = 1 / Float(channels)
        for i in 0..<n { out[i] = (out[i] * scale).squareRoot() }
        return out
    }

    // MARK: Offline rendering (tests)

    /// Renders `frames` of output with the manual rendering engine; the
    /// left channel.
    func renderOffline(frames: AVAudioFrameCount) -> [Float] {
        queue.sync {
            guard offlineEnabled,
                let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frames)
            else { return [] }
            guard (try? engine.renderOffline(frames, to: buffer)) != nil, let data = buffer.floatChannelData else { return [] }
            return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
        }
    }

    /// Waits for the handlers queued so far.
    func flush() { queue.sync {} }

    /// What the system's route-change notification triggers (the notification
    /// needs real hardware, so tests call this).
    func simulateConfigurationChange(generation: Int? = nil) { queue.sync { handleConfigurationChange(generation: generation) } }

    /// What the system's route-change notification triggers (tests).
    func simulateRouteChange(_ reason: RouteChangeReason) { queue.sync { handleRouteChange(reason) } }
    func simulateDefaultOutputChange() { queue.sync { handleDefaultOutputChange() } }
    func simulateSystemSleep() { queue.sync { handleSystemSleep() } }

    /// Test seam: runs inside the guard of `connectGraph` (a test raises an
    /// NSException here, as AVAudioEngine does).
    var testFault: (() -> Void)?
    /// Test seam: runs after each node is attached (with 1, 2, 3), before the
    /// connections (a graph modified halfway).
    var testFaultAfterAttach: ((Int) -> Void)?
    /// Test seam: inside the guard of a volume write.
    var testVolumeFault: (() -> Void)?
    /// Test seam: the output's (sample rate, channels), instead of the engine's.
    var outputProbe: (() -> (Double, AVAudioChannelCount))?
    /// Test seam: runs inside the first cleanup step of `rollBackGraph` (a
    /// cleanup that fails).
    var testFaultInRollback: (() -> Void)?

    /// The mixer's volume (tests).
    var mixerVolume: Float { queue.sync { engine.mainMixerNode.outputVolume } }

    /// Test seam: make every `schedule` fail as a read error would.
    var failScheduling = false
}
