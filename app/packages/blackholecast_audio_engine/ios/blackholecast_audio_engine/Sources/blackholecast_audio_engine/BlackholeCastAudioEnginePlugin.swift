import BlackholeCastDSP
import BlackholeCastEngine
import Flutter

/// Registers the engine API: the Pigeon host API over `AudioEngineController`
/// (all the audio work lives in `BlackholeCastEngine` and `BlackholeCastDSP`).
public final class BlackholeCastAudioEnginePlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        let messenger = registrar.messenger()
        let bridge = EventBridge(events: AudioEngineEvents(binaryMessenger: messenger))
        let api = NativeAudioEngine(controller: AudioEngineController(sink: bridge))
        AudioEngineHostApiSetup.setUp(binaryMessenger: messenger, api: api)
    }
}

/// Host API: forwards each command to the controller, turning its failures
/// into the `PlatformException` the app sees.
///
/// ORDER: Pigeon starts each command in a `@MainActor` Task, in arrival order.
/// This target is built with `NonisolatedNonsendingByDefault` (Package.swift),
/// so an `async` call here runs on the caller's actor without a hop and the
/// body below reaches the controller's synchronous enqueue (`play(completion:)`
/// and friends) before its first suspension: commands land on the controller
/// queue in the order they arrived, and only the reply is awaited.
final class NativeAudioEngine: AudioEngineHostApi {
    private let controller: AudioEngineController

    init(controller: AudioEngineController) {
        self.controller = controller
    }

    func load(localPath: String, startMs: Int64) async throws -> Int64? {
        try await wait { controller.load(path: localPath, startMs: startMs, completion: $0) }
    }

    func play() async throws { try await wait { controller.play(completion: $0) } }

    func pause() async throws { try await wait { controller.pause(completion: $0) } }

    func seek(positionMs: Int64) async throws {
        try await wait { controller.seek(positionMs: positionMs, completion: $0) }
    }

    func setSpeed(speed: Double) async throws {
        try await wait { controller.setSpeed(speed, completion: $0) }
    }

    func setTrimLevel(level: EngineTrimLevel) async throws {
        let mapped: TrimLevel
        switch level {
        case .off: mapped = .off
        case .light: mapped = .light
        case .medium: mapped = .medium
        case .strong: mapped = .strong
        }
        try await wait { controller.setTrimLevel(mapped, completion: $0) }
    }

    func setBoost(enabled: Bool) async throws {
        try await wait { controller.setBoost(enabled, completion: $0) }
    }

    func dispose() async throws { try await wait { controller.dispose(completion: $0) } }

    /// Starts the command (synchronously) and waits for its reply.
    private func wait<T>(_ start: (@escaping AudioEngineController.Completion<T>) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            start { result in
                switch result {
                case .success(let value): continuation.resume(returning: value)
                case .failure(let failure):
                    continuation.resume(throwing: PigeonError(code: failure.code, message: failure.message, details: nil))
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
