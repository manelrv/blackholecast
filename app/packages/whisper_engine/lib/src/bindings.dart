import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show File, FileSystemException, Platform;

import 'package:ffi/ffi.dart';

import 'backend.dart';
import 'cpu_baseline.dart';

/// Must match BHC_API_VERSION in src/bhc_whisper.h.
const int kBhcApiVersion = 2;

typedef ProgressNative = Void Function(Int32 percent, Pointer<Void> user);
typedef ProgressCallbackPointer = Pointer<NativeFunction<ProgressNative>>;

/// Lookups into the native library, one set per isolate.
class Bindings {
  Bindings._(DynamicLibrary lib)
    : apiVersion = lib.lookupFunction<Int32 Function(), int Function()>(
        'bhc_api_version',
      ),
      engineLoad = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Utf8>,
              Int32,
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              Int32,
            ),
            int Function(
              Pointer<Utf8>,
              int,
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              int,
            )
          >('bhc_engine_load'),
      engineFree = lib
          .lookupFunction<
            Void Function(Pointer<Void>),
            void Function(Pointer<Void>)
          >('bhc_engine_free'),
      engineCancel = lib
          .lookupFunction<
            Void Function(Pointer<Void>, Int64),
            void Function(Pointer<Void>, int)
          >('bhc_engine_cancel'),
      transcribe = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Int64,
              Pointer<Utf8>,
              Int64,
              Int64,
              Pointer<Utf8>,
              Int32,
              Pointer<Utf8>,
              ProgressCallbackPointer,
              Pointer<Void>,
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              Int32,
            ),
            int Function(
              Pointer<Void>,
              int,
              Pointer<Utf8>,
              int,
              int,
              Pointer<Utf8>,
              int,
              Pointer<Utf8>,
              ProgressCallbackPointer,
              Pointer<Void>,
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              int,
            )
          >('bhc_transcribe'),
      resultCount = lib
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('bhc_result_count'),
      resultT0 = lib
          .lookupFunction<
            Int64 Function(Pointer<Void>, Int32),
            int Function(Pointer<Void>, int)
          >('bhc_result_t0_ms'),
      resultT1 = lib
          .lookupFunction<
            Int64 Function(Pointer<Void>, Int32),
            int Function(Pointer<Void>, int)
          >('bhc_result_t1_ms'),
      resultText = lib
          .lookupFunction<
            Pointer<Utf8> Function(Pointer<Void>, Int32),
            Pointer<Utf8> Function(Pointer<Void>, int)
          >('bhc_result_text'),
      resultNoSpeech = lib
          .lookupFunction<
            Float Function(Pointer<Void>, Int32),
            double Function(Pointer<Void>, int)
          >('bhc_result_no_speech_prob'),
      resultFree = lib
          .lookupFunction<
            Void Function(Pointer<Void>),
            void Function(Pointer<Void>)
          >('bhc_result_free'),
      audioDuration = lib
          .lookupFunction<
            Int32 Function(
              Pointer<Utf8>,
              Pointer<Int64>,
              Pointer<Uint8>,
              Int32,
            ),
            int Function(Pointer<Utf8>, Pointer<Int64>, Pointer<Uint8>, int)
          >('bhc_audio_duration_ms');

  final int Function() apiVersion;
  final int Function(
    Pointer<Utf8>,
    int,
    Pointer<Pointer<Void>>,
    Pointer<Uint8>,
    int,
  )
  engineLoad;
  final void Function(Pointer<Void>) engineFree;
  final void Function(Pointer<Void>, int) engineCancel;
  final int Function(
    Pointer<Void>,
    int,
    Pointer<Utf8>,
    int,
    int,
    Pointer<Utf8>,
    int,
    Pointer<Utf8>,
    ProgressCallbackPointer,
    Pointer<Void>,
    Pointer<Pointer<Void>>,
    Pointer<Uint8>,
    int,
  )
  transcribe;
  final int Function(Pointer<Void>) resultCount;
  final int Function(Pointer<Void>, int) resultT0;
  final int Function(Pointer<Void>, int) resultT1;
  final Pointer<Utf8> Function(Pointer<Void>, int) resultText;
  final double Function(Pointer<Void>, int) resultNoSpeech;
  final void Function(Pointer<Void>) resultFree;
  final int Function(Pointer<Utf8>, Pointer<Int64>, Pointer<Uint8>, int)
  audioDuration;

  static Bindings? _cached;

  /// Opens the native library of this platform. Throws
  /// [WhisperErrorCode.unavailable] when it is not part of the build.
  static Bindings open() {
    final cached = _cached;
    if (cached != null) return cached;
    final DynamicLibrary lib;
    try {
      // Before any load, the development hook included: the library's static
      // initializers already use the build's CPU baseline.
      if (Platform.isLinux) _checkLinuxCpu();
      if (Platform.isWindows) _checkWindowsCpu();
      // Development hook for host tools (tool/native_smoke.sh): load a shared
      // library built from the same sources instead of the app's own.
      final override = Platform.environment['WHISPER_ENGINE_LIB'];
      if (override != null && override.isNotEmpty) {
        lib = DynamicLibrary.open(override);
      } else if (Platform.isIOS || Platform.isMacOS) {
        // Statically linked into the app binary by Swift Package Manager.
        lib = DynamicLibrary.process();
      } else if (Platform.isAndroid || Platform.isLinux) {
        // Linux: installed in the bundle's lib/, on the runner's RUNPATH.
        lib = DynamicLibrary.open('libwhisper_engine.so');
      } else if (Platform.isWindows) {
        // Next to the executable, where the bundle installs it.
        lib = DynamicLibrary.open('whisper_engine.dll');
      } else {
        throw const WhisperException(
          WhisperErrorCode.unavailable,
          'on-device transcription is not available on this platform',
        );
      }
      final b = Bindings._(lib);
      if (b.apiVersion() != kBhcApiVersion) {
        throw WhisperException(
          WhisperErrorCode.unavailable,
          'native library API ${b.apiVersion()}, expected $kBhcApiVersion',
        );
      }
      return _cached = b;
    } on WhisperException {
      rethrow;
    } on ArgumentError catch (e) {
      // dlsym or dlopen failed: the library or a symbol is missing.
      throw WhisperException(
        WhisperErrorCode.unavailable,
        'native library not available: ${e.message}',
      );
    } on UnsupportedError catch (e) {
      throw WhisperException(WhisperErrorCode.unavailable, '$e');
    }
  }
}

/// Refuses a CPU below the library's baseline before it is loaded: the
/// library's static initializers are compiled for that baseline and would die
/// with SIGILL before `bhc_engine_load` could answer. An unreadable
/// /proc/cpuinfo does not block; the native check decides.
void _checkLinuxCpu() {
  final String cpuinfo;
  try {
    cpuinfo = File('/proc/cpuinfo').readAsStringSync();
  } on FileSystemException {
    return;
  }
  final missing = missingCpuBaseline(cpuinfo, Abi.current());
  if (missing != null) {
    throw WhisperException(
      WhisperErrorCode.cpuUnsupported,
      'this CPU lacks $missing, which on-device transcription needs',
    );
  }
}

/// The Windows counterpart of [_checkLinuxCpu], from `IsProcessorFeaturePresent`.
void _checkWindowsCpu() {
  final isPresent = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Int32 Function(Uint32), int Function(int)>(
        'IsProcessorFeaturePresent',
      );
  final missing = missingWindowsCpuBaseline(
    (feature) => isPresent(feature) != 0,
    Abi.current(),
    _windowsBuildNumber(),
  );
  if (missing != null) {
    throw WhisperException(
      WhisperErrorCode.cpuUnsupported,
      'this CPU lacks $missing, which on-device transcription needs',
    );
  }
}

/// The Windows build number from `RtlGetVersion` (not subject to the manifest
/// shim of `GetVersionEx`), or 0 when it cannot be read.
int _windowsBuildNumber() {
  // OSVERSIONINFOW: size, major, minor, build (4 x DWORD), platform, then a
  // 128 WCHAR service pack string.
  const size = 276;
  final info = calloc<Uint8>(size);
  try {
    final rtlGetVersion = DynamicLibrary.open('ntdll.dll')
        .lookupFunction<
          Int32 Function(Pointer<Uint8>),
          int Function(Pointer<Uint8>)
        >('RtlGetVersion');
    info.cast<Uint32>().value = size;
    if (rtlGetVersion(info) != 0) return 0;
    return info.cast<Uint32>()[3];
  } on ArgumentError {
    return 0;
  } finally {
    calloc.free(info);
  }
}

/// Reads a NUL-terminated UTF-8 buffer; malformed bytes (a multi-byte
/// character cut by whisper's token boundaries) become U+FFFD.
String readUtf8Buffer(Pointer<Uint8> buffer, int capacity) {
  final bytes = buffer.asTypedList(capacity);
  var end = bytes.indexOf(0);
  if (end < 0) end = capacity;
  return const Utf8Decoder(allowMalformed: true).convert(bytes, 0, end);
}

/// The C error codes (BHC_ERR_*).
WhisperErrorCode errorCodeFromNative(int rc) => switch (rc) {
  1 => WhisperErrorCode.cancelled,
  2 => WhisperErrorCode.argument,
  3 => WhisperErrorCode.model,
  4 => WhisperErrorCode.decode,
  5 => WhisperErrorCode.unsupportedFormat,
  7 => WhisperErrorCode.cpuUnsupported,
  8 => WhisperErrorCode.busy,
  _ => WhisperErrorCode.engine,
};
