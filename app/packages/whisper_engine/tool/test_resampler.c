// Host unit test of src/bhc_resample.c (the Android decoder's resampler).
//   cc -O2 -I../src ../src/bhc_resample.c test_resampler.c -lm -o /tmp/test_resampler && /tmp/test_resampler
// Feeds a 1 kHz sine at 44.1 kHz, 48 kHz and 22.05 kHz in uneven blocks and
// checks the 16 kHz output: length, amplitude and frequency; and that a 10 kHz
// tone (above the output Nyquist) is attenuated.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "bhc_resample.h"

static int check_rate(int in_rate, double freq, double* amp_out, double* rms_ratio) {
  const int seconds = 3;
  size_t n_in = (size_t)in_rate * seconds;
  float* in = malloc(n_in * sizeof(float));
  for (size_t i = 0; i < n_in; i++) in[i] = (float)sin(2 * M_PI * freq * i / in_rate);
  bhc_resampler* r = bhc_resampler_new(in_rate, 16000);
  float* out = malloc((bhc_resampler_max_out(r, n_in) + 16) * sizeof(float));
  size_t n_out = 0, pos = 0;
  size_t blocks[] = {1, 777, 4096, 100, 8192};
  int b = 0;
  while (pos < n_in) {
    size_t n = blocks[b++ % 5];
    if (pos + n > n_in) n = n_in - pos;
    n_out += bhc_resampler_process(r, in + pos, n, out + n_out, bhc_resampler_max_out(r, n));
    pos += n;
  }
  // Skip the filter ramp (first and last 100 outputs) when measuring.
  double peak = 0, energy = 0;
  size_t cnt = 0;
  for (size_t i = 100; i + 100 < n_out; i++) {
    if (fabs(out[i]) > peak) peak = fabs(out[i]);
    energy += (double)out[i] * out[i];
    cnt++;
  }
  *amp_out = peak;
  *rms_ratio = sqrt(energy / cnt) / (1.0 / sqrt(2.0));
  size_t expected = (size_t)seconds * 16000;
  int ok = n_out + 40 >= expected && n_out <= expected + 2;
  if (!ok) printf("  length: %zu, expected about %zu\n", n_out, expected);
  // Zero-crossing frequency of the output (only meaningful in the pass band).
  if (freq < 7000) {
    size_t crossings = 0;
    for (size_t i = 101; i + 100 < n_out; i++)
      if (out[i - 1] < 0 && out[i] >= 0) crossings++;
    double f = crossings * 16000.0 / (n_out - 200);
    if (fabs(f - freq) > 5) {
      printf("  frequency %.1f, expected %.1f\n", f, freq);
      ok = 0;
    }
  }
  bhc_resampler_free(r);
  free(in);
  free(out);
  return ok;
}

int main(void) {
  int failed = 0;
  int rates[] = {48000, 44100, 22050, 8000};
  for (int i = 0; i < 4; i++) {
    double amp, rms;
    int ok = check_rate(rates[i], 1000.0, &amp, &rms);
    if (amp < 0.97 || amp > 1.03) ok = 0;
    printf("%d Hz -> 16000, 1 kHz tone: peak %.3f: %s\n", rates[i], amp, ok ? "ok" : "FAIL");
    failed += !ok;
  }
  double amp, rms;
  int ok = check_rate(48000, 10000.0, &amp, &rms);
  printf("48000 Hz -> 16000, 10 kHz tone (alias band): peak %.4f: %s\n", amp, amp < 0.02 && ok ? "ok" : "FAIL");
  failed += !(amp < 0.02 && ok);
  return failed ? 1 : 0;
}
