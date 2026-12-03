// Platform audio decoder, implemented by bhc_decode_apple.m (AVFoundation),
// bhc_decode_android.cpp (MediaExtractor + MediaCodec), bhc_decode_linux.cpp
// (FFmpeg) and bhc_decode_windows.cpp (Media Foundation). Internal to the plugin.
#ifndef BHC_DECODE_H
#define BHC_DECODE_H

#include <stdint.h>

#include "bhc_whisper.h"

#ifdef __cplusplus
extern "C" {
#endif

// Same contract as bhc_decode_pcm16k / bhc_audio_duration_ms.
int bhc_platform_decode(const char* path, int64_t start_ms, int64_t end_ms,
                        const volatile int* cancel, float** out, int64_t* count, char* err,
                        int err_len);
int bhc_platform_duration_ms(const char* path, int64_t* out_ms, char* err, int err_len);

// printf into the caller's error buffer (no-op when buf is NULL).
#if defined(_MSC_VER) && !defined(__clang__)
void bhc_set_error(char* buf, int len, const char* fmt, ...);
#else
void bhc_set_error(char* buf, int len, const char* fmt, ...) __attribute__((format(printf, 3, 4)));
#endif

#ifdef __cplusplus
}
#endif

#endif  // BHC_DECODE_H
