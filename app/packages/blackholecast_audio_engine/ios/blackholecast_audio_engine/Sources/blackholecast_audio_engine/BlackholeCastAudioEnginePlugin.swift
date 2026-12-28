import BlackholeCastDSP
import BlackholeCastEngine
#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif

/// Registers the engine API: the Pigeon host API over `AudioEngineController`
/// (all the audio work lives in `BlackholeCastEngine` and `BlackholeCastDSP`).
public final class BlackholeCastAudioEnginePlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(iOS)
        let messenger = registrar.messenger()
        #else
        let messenger = registrar.messenger
        #endif
        let bridge = EventBridge(events: AudioEngineEvents(binaryMessenger: messenger))
        let api = NativeAudioEngine(controller: AudioEngineController(sink: bridge))
        AudioEngineHostApiSetup.setUp(binaryMessenger: messenger, api: api)
    }
}

/// Host API: forwards each command to the controller, turning its failures
/// into the `PlatformException` the app sees.
///
/// ORDER: Pigeon starts each command in its own `@MainActor` Task, and
/// nothing guarantees those tasks reach this code in the order the calls were
/// made. So order never depends on them: every command carries the `session`
/// and `seq` the app numbered it with, and the `CommandSequencer` hands it to
/// the controller's synchronous enqueue (`play(completion:)` and friends)
/// only after every earlier number has been handed over. Only the reply is
/// awaited.
final class NativeAudioEngine: AudioEngineHostApi {
    private let controller: AudioEngineController
    private let sequencer = CommandSequencer()

    init(controller: AudioEngineController) {
        self.controller = controller
    }

    func load(session: Int64, seq: Int64, localPath: String, startMs: Int64) async throws -> Int64? {
        try await wait(session, seq) { $0.load(path: localPath, startMs: startMs, completion: $1) }
    }

    func play(session: Int64, seq: Int64) async throws {
        try await wait(session, seq) { $0.play(completion: $1) }
    }

    func pause(session: Int64, seq: Int64) async throws {
        try await wait(session, seq) { $0.pause(completion: $1) }
    }

    func seek(session: Int64, seq: Int64, positionMs: Int64) async throws {
        try await wait(session, seq) { $0.seek(positionMs: positionMs, completion: $1) }
    }

    func setSpeed(session: Int64, seq: Int64, speed: Double) async throws {
        try await wait(session, seq) { $0.setSpeed(speed, completion: $1) }
    }

    func setTrimLevel(session: Int64, seq: Int64, level: EngineTrimLevel) async throws {
        let mapped: TrimLevel
        switch level {
        case .off: mapped = .off
        case .light: mapped = .light
        case .medium: mapped = .medium
        case .strong: mapped = .strong
        }
        try await wait(session, seq) { $0.setTrimLevel(mapped, completion: $1) }
    }

    func setBoost(session: Int64, seq: Int64, enabled: Bool) async throws {
        try await wait(session, seq) { $0.setBoost(enabled, completion: $1) }
    }

    func setVolume(session: Int64, seq: Int64, volume: Double) async throws {
        try await wait(session, seq) { $0.setVolume(volume, completion: $1) }
    }

    func dispose(session: Int64, seq: Int64) async throws {
        try await wait(session, seq) { $0.dispose(completion: $1) }
    }

    /// Starts the command, in number order, and waits for its reply.
    private func wait<T>(
        _ session: Int64, _ seq: Int64,
        _ start: @escaping (AudioEngineController, @escaping AudioEngineController.Completion<T>) -> Void
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let controller = self.controller
            sequencer.submit(session: session, seq: seq) {
                start(controller) { result in
                    switch result {
                    case .success(let value): continuation.resume(returning: value)
                    case .failure(let failure):
                        continuation.resume(
                            throwing: PigeonError(code: failure.code, message: failure.message, details: nil))
                    }
                }
            }
        }
    }
}

/// Carries the controller's events to Dart in order, on the main thread: one
/// consumer awaits each message before sending the next.
final class EventBridge: EngineEventSink {
    private enum Message {
        case state(EngineState)
        case position(Int64)
        case duration(Int64)
        case trimmed(Int64)
        case failure(String, String)
    }

    private let continuation: AsyncStream<Message>.Continuation

    init(events: AudioEngineEvents) {
        var captured: AsyncStream<Message>.Continuation!
        let stream = AsyncStream<Message> { captured = $0 }
        continuation = captured
        Task { @MainActor in
            for await message in stream {
                switch message {
                case .state(let state): try? await events.onState(state: state)
                case .position(let ms): try? await events.onPositionMs(positionMs: ms)
                case .duration(let ms): try? await events.onDurationMs(durationMs: ms)
                case .trimmed(let ms): try? await events.onTrimmedMs(trimmedMs: ms)
                case .failure(let code, let message): try? await events.onError(code: code, message: message)
                }
            }
        }
    }

    deinit { continuation.finish() }

    func phase(_ phase: EnginePhase) {
        let state: EngineState
        switch phase {
        case .loading: state = .loading
        case .ready: state = .ready
        case .playing: state = .playing
        case .paused: state = .paused
        case .completed: state = .completed
        case .error: state = .error
        }
        continuation.yield(.state(state))
    }

    func position(ms: Int64) { continuation.yield(.position(ms)) }
    func duration(ms: Int64) { continuation.yield(.duration(ms)) }
    func trimmed(ms: Int64) { continuation.yield(.trimmed(ms)) }
    func failure(code: String, message: String) { continuation.yield(.failure(code, message)) }
}
