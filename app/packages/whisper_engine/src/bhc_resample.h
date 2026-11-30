// Streaming mono resampler (windowed sinc), used by the Android decoder.
// Plain C so it can also be unit-tested on the host (tool/test_resampler.c).
#ifndef BHC_RESAMPLE_H
#define BHC_RESAMPLE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct bhc_resampler bhc_resampler;

bhc_resampler* bhc_resampler_new(int in_rate, int out_rate);
void bhc_resampler_free(bhc_resampler* r);

// Consumes n_in samples; appends the produced samples to out (capacity
// out_cap) and returns how many were written. Size out with
// bhc_resampler_max_out(r, n_in).
size_t bhc_resampler_process(bhc_resampler* r, const float* in, size_t n_in, float* out,
                             size_t out_cap);
size_t bhc_resampler_max_out(const bhc_resampler* r, size_t n_in);

#ifdef __cplusplus
}
#endif

#endif  // BHC_RESAMPLE_H
