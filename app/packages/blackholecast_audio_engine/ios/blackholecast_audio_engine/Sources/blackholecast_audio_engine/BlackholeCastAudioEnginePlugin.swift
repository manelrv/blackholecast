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
final class NativeAudioEngine: AudioEngineHostApi {
    private let controller: AudioEngineController

    init(controller: AudioEngineController) {
        self.controller = controller
    }

    func load(localPath: String, startMs: Int64) async throws -> Int64? {
        try await wrap { try await self.controller.load(path: localPath, startMs: startMs) }
    }

    func play() async throws { try await wrap { try await self.controller.play() } }

    func pause() async throws { try await wrap { try await self.controller.pause() } }

    func seek(positionMs: Int64) async throws {
        try await wrap { try await self.controller.seek(positionMs: positionMs) }
    }

    func setSpeed(speed: Double) async throws {
        try await wrap { try await self.controller.setSpeed(speed) }
    }

    func setTrimLevel(level: EngineTrimLevel) async throws {
        let mapped: TrimLevel
        switch level {
        case .off: mapped = .off
        case .light: mapped = .light
        case .medium: mapped = .medium
        case .strong: mapped = .strong
        }
        try await wrap { try await self.controller.setTrimLevel(mapped) }
    }

    func setBoost(enabled: Bool) async throws {
        try await wrap { try await self.controller.setBoost(enabled) }
    }

    func dispose() async throws { try await wrap { try await self.controller.dispose() } }

    private func wrap<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let failure as EngineFailure {
            throw PigeonError(code: failure.code, message: failure.message, details: nil)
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
