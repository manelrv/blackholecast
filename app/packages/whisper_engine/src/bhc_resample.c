#include "bhc_resample.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

// Band-limited interpolation with a Blackman-windowed sinc, sampled in a table
// (BHC_PHASES entries per input sample, linear interpolation between entries).
#define BHC_ZERO_CROSSINGS 12
#define BHC_PHASES 256

struct bhc_resampler {
  double ratio;      // input samples per output sample
  double half;       // kernel half width, in input samples
  float* table;      // kernel for |x| in [0, half], BHC_PHASES entries per sample
  size_t table_len;  // number of table entries
  float* buf;        // input samples [buf_start, buf_start + buf_len)
  size_t buf_cap;
  size_t buf_len;
  long long buf_start;  // absolute index (in input samples) of buf[0]
  long long n_out;      // output samples produced so far
};

static double sinc(double x) {
  if (fabs(x) < 1e-9) return 1.0;
  return sin(M_PI * x) / (M_PI * x);
}

bhc_resampler* bhc_resampler_new(int in_rate, int out_rate) {
  if (in_rate <= 0 || out_rate <= 0) return NULL;
  bhc_resampler* r = (bhc_resampler*)calloc(1, sizeof(*r));
  if (!r) return NULL;
  r->ratio = (double)in_rate / (double)out_rate;
  // Cutoff (cycles per input sample): below both Nyquist limits, with a small
  // guard band.
  double fc = 0.5 * (r->ratio > 1.0 ? 1.0 / r->ratio : 1.0) * 0.96;
  r->half = BHC_ZERO_CROSSINGS / (2.0 * fc);
  r->table_len = (size_t)ceil(r->half * BHC_PHASES) + 2;
  r->table = (float*)malloc(r->table_len * sizeof(float));
  if (!r->table) {
    free(r);
    return NULL;
  }
  for (size_t k = 0; k < r->table_len; k++) {
    double x = (double)k / BHC_PHASES;
    double t = x / r->half;  // window argument in [0, 1]
    double w = t >= 1.0 ? 0.0 : 0.42 + 0.5 * cos(M_PI * t) + 0.08 * cos(2.0 * M_PI * t);
    r->table[k] = (float)(2.0 * fc * sinc(2.0 * fc * x) * w);
  }
  // Start with `half` zeros of history so the first outputs see silence before
  // the stream, not garbage.
  size_t pre = (size_t)ceil(r->half) + 1;
  r->buf_cap = pre + 4096;
  r->buf = (float*)calloc(r->buf_cap, sizeof(float));
  if (!r->buf) {
    free(r->table);
    free(r);
    return NULL;
  }
  r->buf_len = pre;
  r->buf_start = -(long long)pre;
  return r;
}

void bhc_resampler_free(bhc_resampler* r) {
  if (!r) return;
  free(r->table);
  free(r->buf);
  free(r);
}

size_t bhc_resampler_max_out(const bhc_resampler* r, size_t n_in) {
  return (size_t)((double)n_in / r->ratio) + 2;
}

static inline float kernel(const bhc_resampler* r, double x) {
  double a = fabs(x) * BHC_PHASES;
  size_t k = (size_t)a;
  if (k + 1 >= r->table_len) return 0.0f;
  float f = (float)(a - (double)k);
  return r->table[k] + (r->table[k + 1] - r->table[k]) * f;
}

size_t bhc_resampler_process(bhc_resampler* r, const float* in, size_t n_in, float* out,
                             size_t out_cap) {
  if (n_in > 0) {
    if (r->buf_len + n_in > r->buf_cap) {
      size_t cap = r->buf_cap;
      while (cap < r->buf_len + n_in) cap *= 2;
      float* nb = (float*)realloc(r->buf, cap * sizeof(float));
      if (!nb) return 0;
      r->buf = nb;
      r->buf_cap = cap;
    }
    memcpy(r->buf + r->buf_len, in, n_in * sizeof(float));
    r->buf_len += n_in;
  }

  size_t produced = 0;
  long long buf_end = r->buf_start + (long long)r->buf_len;  // exclusive
  while (produced < out_cap) {
    double pos = (double)r->n_out * r->ratio;
    long long first = (long long)ceil(pos - r->half);
    long long last = (long long)floor(pos + r->half);
    if (last >= buf_end) break;  // need more input
    double acc = 0.0, wsum = 0.0;
    for (long long i = first; i <= last; i++) {
      float w = kernel(r, (double)i - pos);
      wsum += w;
      if (i >= r->buf_start) acc += (double)w * r->buf[i - r->buf_start];
    }
    out[produced++] = wsum > 1e-6 ? (float)(acc / wsum) : 0.0f;
    r->n_out++;
  }

  // Drop input that no future output can reach.
  double next = (double)r->n_out * r->ratio;
  long long keep_from = (long long)floor(next - r->half) - 1;
  if (keep_from > r->buf_start) {
    size_t drop = (size_t)(keep_from - r->buf_start);
    if (drop > r->buf_len) drop = r->buf_len;
    memmove(r->buf, r->buf + drop, (r->buf_len - drop) * sizeof(float));
    r->buf_len -= drop;
    r->buf_start += (long long)drop;
  }
  return produced;
}
