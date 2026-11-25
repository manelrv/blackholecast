/// Native audio engine with silence trimming and voice boost.
///
/// The Pigeon API in `pigeons/messages.dart` is wrapped by [AudioEngineChannel]
/// (commands + one event stream, all in source time). The `PlaybackEngine`
/// adapter lives in the app (`NativeEffectsEngine`), which owns that seam.
library;

export 'src/channel.dart';
export 'src/messages.g.dart' show EngineState, EngineTrimLevel;
