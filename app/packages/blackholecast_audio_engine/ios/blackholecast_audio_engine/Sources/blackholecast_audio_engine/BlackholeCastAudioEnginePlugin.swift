import Flutter

/// Registers the engine API. Stub: every command fails with `unsupported`
/// until the AVAudioEngine implementation lands (listen-better E6).
public final class BlackholeCastAudioEnginePlugin: NSObject, FlutterPlugin {
    private let events: AudioEngineEvents

    init(events: AudioEngineEvents) {
        self.events = events
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let messenger = registrar.messenger()
        let plugin = BlackholeCastAudioEnginePlugin(events: AudioEngineEvents(binaryMessenger: messenger))
        AudioEngineHostApiSetup.setUp(binaryMessenger: messenger, api: UnsupportedAudioEngine(events: plugin.events))
    }
}

private func unsupported() -> PigeonError {
    PigeonError(code: "unsupported", message: "The native audio engine is not implemented yet.", details: nil)
}

/// Host API that does nothing but report `unsupported`.
final class UnsupportedAudioEngine: AudioEngineHostApi {
    private let events: AudioEngineEvents

    init(events: AudioEngineEvents) {
        self.events = events
    }

    func load(localPath: String, startMs: Int64) async throws -> Int64? {
        let error = unsupported()
        let events = self.events
        Task { @MainActor in try? await events.onError(code: error.code, message: error.message ?? "") }
        throw error
    }

    func play() throws { throw unsupported() }
    func pause() throws { throw unsupported() }
    func seek(positionMs: Int64) async throws { throw unsupported() }
    func setSpeed(speed: Double) throws { throw unsupported() }
    func setTrimLevel(level: EngineTrimLevel) throws { throw unsupported() }
    func setBoost(enabled: Bool) throws { throw unsupported() }
    func dispose() throws {}
}
