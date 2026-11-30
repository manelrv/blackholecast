/// On-device speech-to-text: whisper.cpp behind a small, isolate-friendly API.
///
/// [WhisperBackend] is the contract; [NativeWhisperBackend] implements it with
/// dart:ffi (iOS, macOS, Android). Importing this library never loads the
/// native code, so it is safe in tests on any host.
library;

export 'src/backend.dart';
export 'src/native_backend.dart' show NativeWhisperBackend;
