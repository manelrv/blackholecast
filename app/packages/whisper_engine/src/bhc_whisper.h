// C API of the whisper_engine plugin, called from Dart through dart:ffi.
//
// Everything here is blocking: Dart runs each call on a worker isolate, never on
// the UI isolate. Times are milliseconds. Errors are returned as a BHC_* code
// plus a UTF-8 message in the caller's buffer.
#ifndef BHC_WHISPER_H
#define BHC_WHISPER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// `used` + default visibility keep the symbols through dead-stripping, so
// DynamicLibrary.process() can find them in the iOS and macOS app binary.
#if defined(_WIN32)
// Exported from whisper_engine.dll (loaded with DynamicLibrary.open).
#define BHC_API __declspec(dllexport)
#else
#define BHC_API __attribute__((visibility("default"))) __attribute__((used))
#endif

enum {
  BHC_OK = 0,
  BHC_ERR_CANCELLED = 1,
  BHC_ERR_ARGUMENT = 2,
  BHC_ERR_MODEL = 3,
  BHC_ERR_DECODE = 4,
  BHC_ERR_UNSUPPORTED_FORMAT = 5,
  BHC_ERR_ENGINE = 6,
  BHC_ERR_CPU_UNSUPPORTED = 7,
  BHC_ERR_BUSY = 8,
};

// Bumped when this header changes incompatibly (checked by the Dart side).
#define BHC_API_VERSION 2

BHC_API int bhc_api_version(void);
// The pinned whisper.cpp version, e.g. "1.9.6".
BHC_API const char* bhc_whisper_version(void);
// whisper.cpp's system info string (CPU features, backends).
BHC_API const char* bhc_system_info(void);
// 1 logs every whisper.cpp / ggml message to stderr, 0 (default) logs errors only.
BHC_API void bhc_set_verbose(int verbose);

typedef struct bhc_engine bhc_engine;
typedef struct bhc_result bhc_result;

// Loads a ggml model file. use_gpu: Metal on iOS and macOS, ignored on Android.
BHC_API int bhc_engine_load(const char* model_path, int use_gpu, bhc_engine** out,
                            char* err, int err_len);
BHC_API void bhc_engine_free(bhc_engine* engine);
// Aborts the bhc_transcribe call that was given `op_id` (safe from any thread).
// A cancel only ever concerns that operation: it works when issued just before
// the call starts, and does nothing once the call has returned, so it can never
// abort a later call. op_id must be non-zero and unique per call (0 = no id).
BHC_API void bhc_engine_cancel(bhc_engine* engine, int64_t op_id);
// 1 when the model runs on the GPU backend.
BHC_API int bhc_engine_uses_gpu(const bhc_engine* engine);

// Called on the thread that runs bhc_transcribe with a value from 0 to 100.
typedef void (*bhc_progress_fn)(int percent, void* user);

// Decodes [start_ms, end_ms) of the audio file to 16 kHz mono float PCM and
// transcribes it. end_ms < 0 means until the end of the file. Segment times in
// the result are relative to start_ms. `language` is a whisper language code
// ("en", "es", "ca"...) and is required. vad_model_path may be NULL (no VAD).
// `op_id` names this call for bhc_engine_cancel.
BHC_API int bhc_transcribe(bhc_engine* engine, int64_t op_id, const char* audio_path, int64_t start_ms,
                           int64_t end_ms, const char* language, int n_threads,
                           const char* vad_model_path, bhc_progress_fn progress,
                           void* progress_user, bhc_result** out, char* err, int err_len);

BHC_API int bhc_result_count(const bhc_result* result);
BHC_API int64_t bhc_result_t0_ms(const bhc_result* result, int index);
BHC_API int64_t bhc_result_t1_ms(const bhc_result* result, int index);
BHC_API const char* bhc_result_text(const bhc_result* result, int index);
BHC_API float bhc_result_no_speech_prob(const bhc_result* result, int index);
BHC_API void bhc_result_free(bhc_result* result);

// Duration of the first audio track, in ms.
BHC_API int bhc_audio_duration_ms(const char* audio_path, int64_t* out_ms, char* err,
                                  int err_len);

// Decodes [start_ms, end_ms) to 16 kHz mono float PCM (malloc'd, free with
// bhc_free). `cancel` may be NULL; the decoder stops with BHC_ERR_CANCELLED when
// *cancel becomes non-zero.
BHC_API int bhc_decode_pcm16k(const char* audio_path, int64_t start_ms, int64_t end_ms,
                              const volatile int* cancel, float** out_samples,
                              int64_t* out_count, char* err, int err_len);
BHC_API void bhc_free(void* ptr);

#ifdef __cplusplus
}
#endif

#endif  // BHC_WHISPER_H
