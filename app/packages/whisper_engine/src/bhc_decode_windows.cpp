// Windows decoder: Media Foundation (the codecs Windows ships: mp3, aac/m4a,
// wav, flac, and ogg/opus where the installed codecs allow) decodes the first
// audio stream through an IMFSourceReader as 32-bit float PCM; the channels
// are averaged to mono and bhc_resample.c brings it to 16 kHz, one time range
// at a time. Nothing is bundled: a container or codec Windows lacks is reported
// as BHC_ERR_UNSUPPORTED_FORMAT (bhc_mf_error.h says which HRESULTs mean that;
// a locked file, no memory or a COM failure is BHC_ERR_DECODE). Buffers are
// placed by their own sample times (bhc_timeline.h), so a gap in the stream
// becomes silence instead of shifting what follows, and a damaged stretch is
// skipped (a bounded number of consecutive read errors) like the Linux decoder.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>

#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "bhc_decode.h"
#include "bhc_mf_error.h"
#include "bhc_resample.h"
#include "bhc_timeline.h"

namespace {

template <typename T>
struct ComPtr {
  T* p = nullptr;
  ComPtr() = default;
  ComPtr(const ComPtr&) = delete;
  ComPtr& operator=(const ComPtr&) = delete;
  ~ComPtr() { reset(); }
  void reset() {
    if (p) p->Release();
    p = nullptr;
  }
  T** out() {
    reset();
    return &p;
  }
  T* operator->() const { return p; }
  explicit operator bool() const { return p != nullptr; }
};

// COM and Media Foundation for the calling thread, for the length of one call.
struct MfRuntime {
  bool com_init = false;
  bool mf_init = false;
  HRESULT hr = S_OK;
  MfRuntime() {
    HRESULT c = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    // S_FALSE: already initialised by this thread (balanced the same way).
    // RPC_E_CHANGED_MODE: the thread is an STA; COM is usable, do not undo it.
    if (SUCCEEDED(c)) com_init = true;
    else if (c != RPC_E_CHANGED_MODE) {
      hr = c;
      return;
    }
    hr = MFStartup(MF_VERSION, MFSTARTUP_LITE);
    mf_init = SUCCEEDED(hr);
  }
  ~MfRuntime() {
    if (mf_init) MFShutdown();
    if (com_init) CoUninitialize();
  }
};

bool utf8_to_wide(const char* s, std::wstring& out) {
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, nullptr, 0);
  if (n <= 0) return false;
  out.resize((size_t)n);
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, &out[0], n) <= 0) return false;
  out.resize((size_t)n - 1);
  return true;
}

constexpr int64_t kUnitsPerMs = 10000;  // Media Foundation times are 100 ns

// The audio stream of a file, decoded to float PCM.
struct Source {
  ComPtr<IMFSourceReader> reader;
  UINT32 channels = 0;
  UINT32 rate = 0;
};

// Reads the channel count and rate the reader now delivers.
bool read_format(Source& s) {
  ComPtr<IMFMediaType> type;
  if (FAILED(s.reader->GetCurrentMediaType(MF_SOURCE_READER_FIRST_AUDIO_STREAM, type.out()))) {
    return false;
  }
  if (FAILED(type->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &s.channels)) ||
      FAILED(type->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &s.rate))) {
    return false;
  }
  return s.channels > 0 && s.rate > 0;
}

int open_source(const char* path, Source& s, char* err, int err_len) {
  std::wstring wide;
  if (!path || !utf8_to_wide(path, wide)) {
    bhc_set_error(err, err_len, "invalid audio file path");
    return BHC_ERR_DECODE;
  }
  DWORD attrs = GetFileAttributesW(wide.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY)) {
    bhc_set_error(err, err_len, "cannot read audio file: %s", path);
    return BHC_ERR_DECODE;
  }
  HRESULT hr = MFCreateSourceReaderFromURL(wide.c_str(), nullptr, s.reader.out());
  if (FAILED(hr)) {
    const int code = bhc_mf_open_error_code((unsigned long)hr);
    bhc_set_error(err, err_len,
                  code == BHC_ERR_UNSUPPORTED_FORMAT
                      ? "unsupported or corrupt audio container (0x%08lx)"
                      : "cannot open the audio file (0x%08lx)",
                  (unsigned long)hr);
    return code;
  }
  // Only the first audio stream.
  s.reader->SetStreamSelection(MF_SOURCE_READER_ALL_STREAMS, FALSE);
  hr = s.reader->SetStreamSelection(MF_SOURCE_READER_FIRST_AUDIO_STREAM, TRUE);
  if (FAILED(hr)) {
    const int code = bhc_mf_open_error_code((unsigned long)hr);
    bhc_set_error(err, err_len,
                  code == BHC_ERR_UNSUPPORTED_FORMAT ? "no audio track in file (0x%08lx)"
                                                     : "cannot select the audio track (0x%08lx)",
                  (unsigned long)hr);
    return code;
  }
  ComPtr<IMFMediaType> want;
  if (FAILED(MFCreateMediaType(want.out())) ||
      FAILED(want->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio)) ||
      FAILED(want->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_Float))) {
    bhc_set_error(err, err_len, "out of memory");
    return BHC_ERR_DECODE;
  }
  // The reader loads the decoder for the stream; none installed fails here.
  hr = s.reader->SetCurrentMediaType(MF_SOURCE_READER_FIRST_AUDIO_STREAM, nullptr, want.p);
  if (FAILED(hr)) {
    const int code = bhc_mf_open_error_code((unsigned long)hr);
    bhc_set_error(err, err_len,
                  code == BHC_ERR_UNSUPPORTED_FORMAT
                      ? "no decoder for this audio on this system (0x%08lx)"
                      : "cannot start the audio decoder (0x%08lx)",
                  (unsigned long)hr);
    return code;
  }
  if (!read_format(s)) {
    bhc_set_error(err, err_len, "cannot read the audio format");
    return BHC_ERR_DECODE;
  }
  return BHC_OK;
}

}  // namespace

extern "C" int bhc_platform_duration_ms(const char* path, int64_t* out_ms, char* err,
                                        int err_len) {
  MfRuntime mf;
  if (!mf.mf_init) {
    bhc_set_error(err, err_len, "Media Foundation is not available (0x%08lx)",
                  (unsigned long)mf.hr);
    return BHC_ERR_DECODE;
  }
  Source s;
  int rc = open_source(path, s, err, err_len);
  if (rc != BHC_OK) return rc;
  PROPVARIANT pv;
  PropVariantInit(&pv);
  HRESULT hr = s.reader->GetPresentationAttribute(MF_SOURCE_READER_MEDIASOURCE, MF_PD_DURATION,
                                                  &pv);
  int64_t units = -1;
  if (SUCCEEDED(hr) && pv.vt == VT_UI8) units = (int64_t)pv.uhVal.QuadPart;
  PropVariantClear(&pv);
  if (units <= 0) {
    bhc_set_error(err, err_len, "unknown audio duration");
    return BHC_ERR_DECODE;
  }
  *out_ms = (units + kUnitsPerMs / 2) / kUnitsPerMs;
  return BHC_OK;
}

extern "C" int bhc_platform_decode(const char* path, int64_t start_ms, int64_t end_ms,
                                   const volatile int* cancel, float** out, int64_t* count,
                                   char* err, int err_len) {
  *out = nullptr;
  *count = 0;
  MfRuntime mf;
  if (!mf.mf_init) {
    bhc_set_error(err, err_len, "Media Foundation is not available (0x%08lx)",
                  (unsigned long)mf.hr);
    return BHC_ERR_DECODE;
  }
  Source s;
  int rc = open_source(path, s, err, err_len);
  if (rc != BHC_OK) return rc;

  const int64_t start_us = start_ms * 1000;
  const int64_t end_us = end_ms < 0 ? INT64_MAX : end_ms * 1000;
  // Ranges are elapsed time from the start of the stream, which is what the
  // sample times of the reader are.
  if (start_ms > 0) {
    PROPVARIANT pos;
    PropVariantInit(&pos);
    pos.vt = VT_I8;
    pos.hVal.QuadPart = start_ms * kUnitsPerMs;
    // On failure decoding starts at the beginning and the samples before the
    // range are dropped below.
    s.reader->SetCurrentPosition(GUID_NULL, pos);
    PropVariantClear(&pos);
  }

  bhc_resampler* resampler = nullptr;
  int resampler_rate = 0;
  struct ResamplerGuard {
    bhc_resampler** r;
    ~ResamplerGuard() { bhc_resampler_free(*r); }
  } rguard{&resampler};

  const int64_t max_samples = end_ms < 0 ? INT64_MAX : (end_ms - start_ms) * 16;
  std::vector<float> result;
  if (end_ms >= 0) result.reserve((size_t)max_samples + 16000);
  std::vector<float> mono, resampled;

  auto emit = [&](const float* in, size_t n) {
    if (n == 0) return;
    size_t cap = bhc_resampler_max_out(resampler, n);
    resampled.resize(cap);
    size_t produced = bhc_resampler_process(resampler, in, n, resampled.data(), cap);
    result.insert(result.end(), resampled.begin(), resampled.begin() + produced);
  };

  bhc::Timeline timeline(start_us, end_us);
  const int kSkip = -1;  // a damaged sample: counted and skipped

  auto take_sample = [&](IMFSample* sample, LONGLONG sample_time) -> int {
    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(sample->ConvertToContiguousBuffer(buffer.out()))) return kSkip;
    BYTE* data = nullptr;
    DWORD bytes = 0;
    if (FAILED(buffer->Lock(&data, nullptr, &bytes))) return kSkip;
    const int64_t frames = (int64_t)(bytes / sizeof(float) / s.channels);
    if (frames > 0) {
      mono.resize((size_t)frames);
      const float* in = reinterpret_cast<const float*>(data);
      if (s.channels == 1) {
        memcpy(mono.data(), in, (size_t)frames * sizeof(float));
      } else {
        const float inv = 1.0f / (float)s.channels;
        for (int64_t i = 0; i < frames; i++) {
          float sum = 0;
          for (UINT32 c = 0; c < s.channels; c++) sum += in[i * s.channels + c];
          mono[(size_t)i] = sum * inv;
        }
      }
    }
    buffer->Unlock();
    if (frames <= 0) return BHC_OK;

    if (resampler && resampler_rate != (int)s.rate) {
      // Rate change mid-stream (rare): restart the filter at the new rate.
      bhc_resampler_free(resampler);
      resampler = nullptr;
    }
    if (!resampler) {
      resampler = bhc_resampler_new((int)s.rate, 16000);
      resampler_rate = (int)s.rate;
    }
    // Where the sample says it starts (100 ns to us), not a count of frames.
    const double us_per_frame = 1e6 / (double)s.rate;
    const bhc::Timeline::Step step = timeline.add(sample_time / 10, frames, us_per_frame);
    if (step.silence > 0) {
      std::vector<float> silence((size_t)step.silence, 0.0f);
      emit(silence.data(), silence.size());
    }
    emit(mono.data() + step.first, (size_t)(step.last - step.first));
    return BHC_OK;
  };

  // A damaged stretch (a failed read or sample) is skipped like the Linux
  // decoder skips damaged packets; the stream resumes at the next sample and
  // the timeline fills the hole with silence. Give up after this many errors
  // in a row (a stream the reader can no longer deliver).
  bhc::ErrorBudget budget(64);
  // Counts one failure; true when it was one too many.
  auto too_many_errors = [&](HRESULT hr) {
    if (!budget.failed()) return false;
    bhc_set_error(err, err_len, "cannot decode the audio (0x%08lx)", (unsigned long)hr);
    return true;
  };
  while (!timeline.done()) {
    if (cancel && InterlockedCompareExchange((volatile LONG*)cancel, 0, 0)) {
      return BHC_ERR_CANCELLED;
    }
    DWORD flags = 0;
    LONGLONG time = 0;
    ComPtr<IMFSample> sample;
    HRESULT hr = s.reader->ReadSample(MF_SOURCE_READER_FIRST_AUDIO_STREAM, 0, nullptr, &flags,
                                      &time, sample.out());
    if (FAILED(hr) || (flags & MF_SOURCE_READERF_ERROR)) {
      if (too_many_errors(FAILED(hr) ? hr : E_FAIL)) return BHC_ERR_DECODE;
      continue;
    }
    if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
      if (!read_format(s)) {
        bhc_set_error(err, err_len, "cannot read the audio format");
        return BHC_ERR_DECODE;
      }
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    // A gap tick or a format change carries no data; the next sample's own
    // time places the audio after it.
    if (!sample) continue;
    if (FAILED(sample->GetSampleTime(&time)) || take_sample(sample.p, time) == kSkip) {
      if (too_many_errors(E_FAIL)) return BHC_ERR_DECODE;
      continue;
    }
    budget.succeeded();
  }

  if (!resampler) {
    bhc_set_error(err, err_len, "the decoder produced no audio");
    return BHC_ERR_DECODE;
  }
  // Flush the filter tail with silence.
  std::vector<float> zeros((size_t)(resampler_rate / 100) + 64, 0.0f);
  emit(zeros.data(), zeros.size());

  if ((int64_t)result.size() > max_samples) result.resize((size_t)max_samples);
  float* buf = (float*)malloc(std::max<size_t>(result.size(), 1) * sizeof(float));
  if (!buf) {
    bhc_set_error(err, err_len, "out of memory");
    return BHC_ERR_DECODE;
  }
  memcpy(buf, result.data(), result.size() * sizeof(float));
  *out = buf;
  *count = (int64_t)result.size();
  return BHC_OK;
}
