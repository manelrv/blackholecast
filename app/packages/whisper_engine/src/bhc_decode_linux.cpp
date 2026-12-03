// Linux decoder: FFmpeg (libavformat + libavcodec, the libraries libmpv already
// depends on) decodes the best audio stream of any format the system FFmpeg
// supports (mp3, aac/m4a, ogg vorbis/opus, flac, wav...); libswresample mixes
// it to mono float at the source rate and bhc_resample.c brings it to 16 kHz,
// one time range at a time. Only local files in self-contained audio containers
// are opened (no playlists, no other protocols): see open_source.
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/mathematics.h>
#include <libswresample/swresample.h>
}

#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "bhc_decode.h"
#include "bhc_resample.h"

namespace {

constexpr AVRational kMicros = {1, 1000000};

struct Source {
  AVFormatContext* fmt = nullptr;
  AVCodecContext* dec = nullptr;
  const AVCodec* codec = nullptr;
  int stream = -1;
  ~Source() {
    avcodec_free_context(&dec);
    avformat_close_input(&fmt);
  }
};

int open_source(const char* path, Source& s, char* err, int err_len) {
  if (access(path, R_OK) != 0) {
    bhc_set_error(err, err_len, "cannot read audio file: %s", path);
    return BHC_ERR_DECODE;
  }
  // Only self-contained audio containers, read from a local file: a playlist
  // (HLS, concat, ...) could make FFmpeg open other files or URLs. The mov
  // demuxer is registered as "mov,mp4,m4a,3gp,3g2,mj2" and matroska as
  // "matroska,webm"; each name in the list is matched on its own.
  AVDictionary* opts = nullptr;
  if (av_dict_set(&opts, "protocol_whitelist", "file", 0) < 0 ||
      av_dict_set(&opts, "format_whitelist",
                  "mp3,mov,mp4,m4a,3gp,3g2,mj2,aac,ogg,flac,wav,matroska,webm,mpegts", 0) < 0) {
    // Never open without the restrictions.
    av_dict_free(&opts);
    bhc_set_error(err, err_len, "out of memory");
    return BHC_ERR_DECODE;
  }
  int open_rc = avformat_open_input(&s.fmt, path, nullptr, &opts);
  av_dict_free(&opts);
  if (open_rc < 0 || avformat_find_stream_info(s.fmt, nullptr) < 0) {
    bhc_set_error(err, err_len, "unsupported or corrupt audio container");
    return BHC_ERR_UNSUPPORTED_FORMAT;
  }
  int rc = av_find_best_stream(s.fmt, AVMEDIA_TYPE_AUDIO, -1, -1, &s.codec, 0);
  if (rc == AVERROR_DECODER_NOT_FOUND) {
    const AVCodecDescriptor* d = nullptr;
    for (unsigned i = 0; i < s.fmt->nb_streams && !d; i++) {
      if (s.fmt->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) {
        d = avcodec_descriptor_get(s.fmt->streams[i]->codecpar->codec_id);
      }
    }
    bhc_set_error(err, err_len, "no decoder for %s on this system", d ? d->name : "this audio");
    return BHC_ERR_UNSUPPORTED_FORMAT;
  }
  if (rc < 0) {
    bhc_set_error(err, err_len, "no audio track in file");
    return BHC_ERR_UNSUPPORTED_FORMAT;
  }
  s.stream = rc;
  return BHC_OK;
}

// Converts decoded frames to mono float at their own rate.
struct Mixer {
  SwrContext* swr = nullptr;
  AVChannelLayout layout = {};
  int format = -1;
  int rate = 0;
  ~Mixer() {
    swr_free(&swr);
    av_channel_layout_uninit(&layout);
  }

  bool ensure(const AVFrame* f) {
    if (swr && f->format == format && f->sample_rate == rate &&
        av_channel_layout_compare(&f->ch_layout, &layout) == 0) {
      return true;
    }
    swr_free(&swr);
    av_channel_layout_uninit(&layout);
    if (av_channel_layout_copy(&layout, &f->ch_layout) < 0) return false;
    format = f->format;
    rate = f->sample_rate;
    AVChannelLayout mono = AV_CHANNEL_LAYOUT_MONO;
    if (swr_alloc_set_opts2(&swr, &mono, AV_SAMPLE_FMT_FLT, rate, &layout,
                            (AVSampleFormat)format, rate, 0, nullptr) < 0) {
      return false;
    }
    return swr_init(swr) >= 0;
  }
};

}  // namespace

extern "C" int bhc_platform_duration_ms(const char* path, int64_t* out_ms, char* err,
                                        int err_len) {
  Source s;
  int rc = open_source(path, s, err, err_len);
  if (rc != BHC_OK) return rc;
  const AVStream* st = s.fmt->streams[s.stream];
  int64_t us = -1;
  if (st->duration != AV_NOPTS_VALUE && st->duration > 0) {
    us = av_rescale_q(st->duration, st->time_base, kMicros);
  } else if (s.fmt->duration != AV_NOPTS_VALUE && s.fmt->duration > 0) {
    us = s.fmt->duration;  // AV_TIME_BASE is microseconds
  }
  if (us <= 0) {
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

  AVStream* st = s.fmt->streams[s.stream];
  s.dec = avcodec_alloc_context3(s.codec);
  if (!s.dec || avcodec_parameters_to_context(s.dec, st->codecpar) < 0) {
    bhc_set_error(err, err_len, "cannot start the %s decoder", s.codec->name);
    return BHC_ERR_DECODE;
  }
  s.dec->pkt_timebase = st->time_base;
  if (avcodec_open2(s.dec, s.codec, nullptr) < 0) {
    bhc_set_error(err, err_len, "cannot start the %s decoder", s.codec->name);
    return BHC_ERR_DECODE;
  }

  const int64_t start_us = start_ms * 1000;
  const int64_t end_us = end_ms < 0 ? INT64_MAX : end_ms * 1000;
  // The range is elapsed time; stream timestamps may start above zero (MPEG-TS).
  const int64_t origin_us =
      st->start_time != AV_NOPTS_VALUE ? av_rescale_q(st->start_time, st->time_base, kMicros) : 0;
  if (start_us > 0) {
    // On failure decoding starts at the beginning and the frames before the
    // range are dropped below.
    if (av_seek_frame(s.fmt, s.stream,
                      av_rescale_q(start_us + origin_us, kMicros, st->time_base),
                      AVSEEK_FLAG_BACKWARD) >= 0) {
      avcodec_flush_buffers(s.dec);
    }
  }

  Mixer mixer;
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

  bool reached_end = false;
  int64_t next_us = 0;  // position of the next frame when it carries no timestamp

  // Mixes one decoded frame, keeps the part inside [start_us, end_us).
  auto take_frame = [&](AVFrame* f) -> int {
    if (f->nb_samples <= 0 || f->sample_rate <= 0) return BHC_OK;
    if (!mixer.ensure(f)) {
      bhc_set_error(err, err_len, "cannot convert the %s audio", s.codec->name);
      return BHC_ERR_DECODE;
    }
    if (resampler && resampler_rate != f->sample_rate) {
      // Rate change mid-stream (rare): restart the filter at the new rate.
      bhc_resampler_free(resampler);
      resampler = nullptr;
    }
    if (!resampler) {
      resampler = bhc_resampler_new(f->sample_rate, 16000);
      resampler_rate = f->sample_rate;
    }
    const int64_t frames = f->nb_samples;
    mono.resize((size_t)frames);
    uint8_t* dst = reinterpret_cast<uint8_t*>(mono.data());
    int got = swr_convert(mixer.swr, &dst, (int)frames, (const uint8_t**)f->extended_data,
                          (int)frames);
    if (got < 0) {
      bhc_set_error(err, err_len, "cannot convert the %s audio", s.codec->name);
      return BHC_ERR_DECODE;
    }
    const double us_per_frame = 1e6 / (double)f->sample_rate;
    int64_t pts_us = next_us;
    if (f->best_effort_timestamp != AV_NOPTS_VALUE) {
      pts_us = av_rescale_q(f->best_effort_timestamp, st->time_base, kMicros) - origin_us;
    }
    next_us = pts_us + (int64_t)(frames * us_per_frame);
    // Frames of this buffer inside [start_us, end_us).
    int64_t first = 0;
    if (pts_us < start_us) {
      first = (int64_t)std::ceil((double)(start_us - pts_us) / us_per_frame);
    }
    int64_t last = got;
    if (end_us != INT64_MAX && next_us > end_us) {
      last = (int64_t)std::ceil((double)(end_us - pts_us) / us_per_frame);
      reached_end = true;
    }
    first = std::min<int64_t>(first, got);
    last = std::max(first, std::min<int64_t>(last, got));
    emit(mono.data() + first, (size_t)(last - first));
    return BHC_OK;
  };

  AVPacket* pkt = av_packet_alloc();
  AVFrame* frame = av_frame_alloc();
  struct AvGuard {
    AVPacket** p;
    AVFrame** f;
    ~AvGuard() {
      av_packet_free(p);
      av_frame_free(f);
    }
  } aguard{&pkt, &frame};
  if (!pkt || !frame) {
    bhc_set_error(err, err_len, "out of memory");
    return BHC_ERR_DECODE;
  }

  // Receives every frame the decoder has ready.
  auto drain = [&]() -> int {
    while (!reached_end) {
      int r = avcodec_receive_frame(s.dec, frame);
      if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) return BHC_OK;
      if (r < 0) return BHC_OK;  // a damaged frame; keep going with the next packet
      int t = take_frame(frame);
      av_frame_unref(frame);
      if (t != BHC_OK) return t;
    }
    return BHC_OK;
  };

  bool input_eof = false;
  while (!reached_end && !input_eof) {
    if (cancel && __atomic_load_n(cancel, __ATOMIC_SEQ_CST)) return BHC_ERR_CANCELLED;
    int r = av_read_frame(s.fmt, pkt);
    if (r < 0) {
      input_eof = true;
      avcodec_send_packet(s.dec, nullptr);  // flush the decoder
    } else if (pkt->stream_index != s.stream) {
      av_packet_unref(pkt);
      continue;
    } else {
      // Damaged packets (common in long podcast files) are skipped.
      avcodec_send_packet(s.dec, pkt);
      av_packet_unref(pkt);
    }
    int d = drain();
    if (d != BHC_OK) return d;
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
