// Android decoder: NDK MediaExtractor + MediaCodec (API 21+, linked from
// libmediandk) decode the first audio track of any format the device supports
// (mp3, aac/m4a, ogg vorbis/opus, flac, wav...) and bhc_resample.c brings it to
// 16 kHz mono float PCM, one time range at a time.
#include <fcntl.h>
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <media/NdkMediaFormat.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "bhc_decode.h"
#include "bhc_resample.h"

namespace {

// MediaFormat "pcm-encoding" values (android.media.AudioFormat.ENCODING_*).
constexpr int32_t kPcm16 = 2;
constexpr int32_t kPcmFloat = 4;

struct Source {
  AMediaExtractor* extractor = nullptr;
  AMediaFormat* format = nullptr;
  int fd = -1;
  int track = -1;
  std::string mime;
  ~Source() {
    if (format) AMediaFormat_delete(format);
    if (extractor) AMediaExtractor_delete(extractor);
    if (fd >= 0) close(fd);
  }
};

int open_source(const char* path, Source& s, char* err, int err_len) {
  s.fd = open(path, O_RDONLY);
  if (s.fd < 0) {
    bhc_set_error(err, err_len, "cannot read audio file: %s", path);
    return BHC_ERR_DECODE;
  }
  struct stat st;
  if (fstat(s.fd, &st) != 0 || st.st_size <= 0) {
    bhc_set_error(err, err_len, "audio file is empty: %s", path);
    return BHC_ERR_DECODE;
  }
  s.extractor = AMediaExtractor_new();
  if (AMediaExtractor_setDataSourceFd(s.extractor, s.fd, 0, (off64_t)st.st_size) != AMEDIA_OK) {
    bhc_set_error(err, err_len, "unsupported or corrupt audio container");
    return BHC_ERR_UNSUPPORTED_FORMAT;
  }
  size_t n = AMediaExtractor_getTrackCount(s.extractor);
  for (size_t i = 0; i < n; i++) {
    AMediaFormat* f = AMediaExtractor_getTrackFormat(s.extractor, i);
    const char* mime = nullptr;
    if (f && AMediaFormat_getString(f, AMEDIAFORMAT_KEY_MIME, &mime) && mime &&
        strncmp(mime, "audio/", 6) == 0) {
      s.track = (int)i;
      s.mime = mime;
      s.format = f;
      return BHC_OK;
    }
    if (f) AMediaFormat_delete(f);
  }
  bhc_set_error(err, err_len, "no audio track in file");
  return BHC_ERR_UNSUPPORTED_FORMAT;
}

struct Pcm {
  int rate = 0;
  int channels = 1;
  int32_t encoding = kPcm16;
};

void read_pcm_format(AMediaFormat* f, Pcm& p) {
  int32_t v;
  if (AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_SAMPLE_RATE, &v) && v > 0) p.rate = v;
  if (AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &v) && v > 0) p.channels = v;
  if (AMediaFormat_getInt32(f, "pcm-encoding", &v)) p.encoding = v;
}

}  // namespace

extern "C" int bhc_platform_duration_ms(const char* path, int64_t* out_ms, char* err,
                                        int err_len) {
  Source s;
  int rc = open_source(path, s, err, err_len);
  if (rc != BHC_OK) return rc;
  int64_t us = 0;
  if (!AMediaFormat_getInt64(s.format, AMEDIAFORMAT_KEY_DURATION, &us) || us <= 0) {
    bhc_set_error(err, err_len, "unknown audio duration");
    return BHC_ERR_DECODE;
  }
  *out_ms = (us + 500) / 1000;
  return BHC_OK;
}

extern "C" int bhc_platform_decode(const char* path, int64_t start_ms, int64_t end_ms,
                                   const volatile int* cancel, float** out, int64_t* count,
                                   char* err, int err_len) {
  *out = nullptr;
  *count = 0;
  Source s;
  int rc = open_source(path, s, err, err_len);
  if (rc != BHC_OK) return rc;

  AMediaCodec* codec = AMediaCodec_createDecoderByType(s.mime.c_str());
  if (!codec) {
    bhc_set_error(err, err_len, "no decoder for %s on this device", s.mime.c_str());
    return BHC_ERR_UNSUPPORTED_FORMAT;
  }
  struct CodecGuard {
    AMediaCodec* c;
    bool started = false;
    ~CodecGuard() {
      if (started) AMediaCodec_stop(c);
      AMediaCodec_delete(c);
    }
  } guard{codec};

  if (AMediaCodec_configure(codec, s.format, nullptr, nullptr, 0) != AMEDIA_OK ||
      AMediaCodec_start(codec) != AMEDIA_OK) {
    bhc_set_error(err, err_len, "cannot start the %s decoder", s.mime.c_str());
    return BHC_ERR_DECODE;
  }
  guard.started = true;

  AMediaExtractor_selectTrack(s.extractor, (size_t)s.track);
  const int64_t start_us = start_ms * 1000;
  const int64_t end_us = end_ms < 0 ? INT64_MAX : end_ms * 1000;
  if (start_us > 0) {
    AMediaExtractor_seekTo(s.extractor, start_us, AMEDIAEXTRACTOR_SEEK_PREVIOUS_SYNC);
  }

  Pcm pcm;
  read_pcm_format(s.format, pcm);
  bhc_resampler* resampler = nullptr;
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

  bool input_eos = false;
  bool output_eos = false;
  bool reached_end = false;
  int idle_rounds = 0;

  while (!output_eos && !reached_end) {
    if (cancel && __atomic_load_n(cancel, __ATOMIC_SEQ_CST)) return BHC_ERR_CANCELLED;
    bool progressed = false;

    if (!input_eos) {
      ssize_t idx = AMediaCodec_dequeueInputBuffer(codec, 2000);
      if (idx >= 0) {
        size_t cap = 0;
        uint8_t* buf = AMediaCodec_getInputBuffer(codec, (size_t)idx, &cap);
        ssize_t n = buf ? AMediaExtractor_readSampleData(s.extractor, buf, cap) : -1;
        int64_t pts = n >= 0 ? AMediaExtractor_getSampleTime(s.extractor) : 0;
        if (n < 0 || pts >= end_us) {
          AMediaCodec_queueInputBuffer(codec, (size_t)idx, 0, 0, 0,
                                       AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
          input_eos = true;
        } else {
          AMediaCodec_queueInputBuffer(codec, (size_t)idx, 0, (size_t)n, (uint64_t)pts, 0);
          AMediaExtractor_advance(s.extractor);
        }
        progressed = true;
      }
    }

    AMediaCodecBufferInfo info;
    ssize_t oidx = AMediaCodec_dequeueOutputBuffer(codec, &info, 2000);
    if (oidx >= 0) {
      progressed = true;
      if (!pcm.rate) {
        AMediaFormat* f = AMediaCodec_getOutputFormat(codec);
        if (f) {
          read_pcm_format(f, pcm);
          AMediaFormat_delete(f);
        }
      }
      if (!resampler && pcm.rate > 0) resampler = bhc_resampler_new(pcm.rate, 16000);
      size_t out_size = 0;
      uint8_t* data = AMediaCodec_getOutputBuffer(codec, (size_t)oidx, &out_size);
      if (data && resampler && info.size > 0) {
        const size_t bytes_per_sample = pcm.encoding == kPcmFloat ? 4 : 2;
        const size_t frame_bytes = bytes_per_sample * (size_t)pcm.channels;
        const int64_t frames = (int64_t)(info.size / frame_bytes);
        const uint8_t* base = data + info.offset;
        const double us_per_frame = 1e6 / (double)pcm.rate;
        // Frames of this buffer inside [start_us, end_us).
        int64_t first = 0;
        if (info.presentationTimeUs < start_us) {
          first = (int64_t)std::ceil((double)(start_us - info.presentationTimeUs) / us_per_frame);
        }
        int64_t last = frames;
        if (end_us != INT64_MAX &&
            info.presentationTimeUs + (int64_t)(frames * us_per_frame) > end_us) {
          last = (int64_t)std::ceil((double)(end_us - info.presentationTimeUs) / us_per_frame);
          reached_end = true;
        }
        first = std::min(first, frames);
        last = std::max(first, std::min(last, frames));
        mono.resize((size_t)(last - first));
        for (int64_t i = first; i < last; i++) {
          float sum = 0;
          for (int c = 0; c < pcm.channels; c++) {
            const uint8_t* p = base + (size_t)i * frame_bytes + (size_t)c * bytes_per_sample;
            if (pcm.encoding == kPcmFloat) {
              float v;
              memcpy(&v, p, 4);
              sum += v;
            } else {
              int16_t v;
              memcpy(&v, p, 2);
              sum += (float)v / 32768.0f;
            }
          }
          mono[(size_t)(i - first)] = sum / (float)pcm.channels;
        }
        emit(mono.data(), mono.size());
      }
      if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) output_eos = true;
      AMediaCodec_releaseOutputBuffer(codec, (size_t)oidx, false);
    } else if (oidx == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
      progressed = true;
      AMediaFormat* f = AMediaCodec_getOutputFormat(codec);
      if (f) {
        Pcm next = pcm;
        read_pcm_format(f, next);
        AMediaFormat_delete(f);
        if (next.rate != pcm.rate && resampler) {
          // Rate change mid-stream (rare): restart the filter at the new rate.
          bhc_resampler_free(resampler);
          resampler = nullptr;
        }
        pcm = next;
        if (!resampler && pcm.rate > 0) resampler = bhc_resampler_new(pcm.rate, 16000);
      }
    } else if (oidx == AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED) {
      progressed = true;
    }

    // Guard against a decoder that stops producing output.
    idle_rounds = progressed ? 0 : idle_rounds + 1;
    if (idle_rounds > 1500) {  // ~6 s of 2 x 2 ms waits
      bhc_set_error(err, err_len, "the %s decoder stalled", s.mime.c_str());
      return BHC_ERR_DECODE;
    }
  }

  if (!resampler) {
    bhc_set_error(err, err_len, "the decoder produced no audio");
    return BHC_ERR_DECODE;
  }
  // Flush the filter tail with silence.
  std::vector<float> zeros((size_t)(pcm.rate / 100) + 64, 0.0f);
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
