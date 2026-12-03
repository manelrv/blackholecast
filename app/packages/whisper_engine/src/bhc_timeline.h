// Places the decoded buffers of a stream on its own timeline and cuts them to
// the range [start_us, end_us), by the time each buffer says it starts (the
// sample time of Media Foundation, the pts of FFmpeg), not by counting frames:
// a gap in the stream (a dropped packet, a discontinuity) would otherwise shift
// everything after it into the wrong place. Header-only and free of platform
// code so tool/test_timeline.cpp checks it on any host. Also the error budget
// of the decode loop.
#ifndef BHC_TIMELINE_H
#define BHC_TIMELINE_H

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>

namespace bhc {

class Timeline {
 public:
  // Buffers that start within this of where the previous one ended are
  // contiguous (timestamps are rounded; no silence for that).
  static constexpr int64_t kGapToleranceUs = 5000;
  // A hole longer than this is not filled with silence (a corrupt timestamp
  // must not allocate hours); the stream is positioned by its time anyway.
  static constexpr int64_t kMaxGapFillUs = 10LL * 60 * 1000000;

  struct Step {
    int64_t silence = 0;  // frames of silence to put before the kept frames
    int64_t first = 0;    // kept frames are [first, last) of the buffer
    int64_t last = 0;
  };

  // end_us INT64_MAX: to the end of the stream.
  Timeline(int64_t start_us, int64_t end_us) : end_us_(end_us), pos_us_(start_us) {}

  // A buffer of `frames` frames starting at pts_us, at `us_per_frame` per frame.
  Step add(int64_t pts_us, int64_t frames, double us_per_frame) {
    Step s;
    if (done_ || frames <= 0) return s;
    // Rounded timestamps: a buffer that starts within the tolerance of where
    // the previous one ended is the next one, neither a gap nor an overlap.
    if (have_expected_ && std::llabs(pts_us - expected_us_) <= kGapToleranceUs) {
      pts_us = expected_us_;
    }
    have_expected_ = true;
    expected_us_ = pts_us + (int64_t)std::llround((double)frames * us_per_frame);
    if (pts_us > pos_us_) {
      // Silence for the hole, up to the end of the range.
      int64_t to = std::min(pts_us, end_us_);
      int64_t hole = to - pos_us_;
      if (hole > 0 && hole <= kMaxGapFillUs) {
        s.silence = (int64_t)std::llround((double)hole / us_per_frame);
      }
      pos_us_ = to;
    }
    // Frames before the range, or already covered (an overlap), are dropped.
    int64_t first = 0;
    if (pts_us < pos_us_) first = (int64_t)std::ceil((double)(pos_us_ - pts_us) / us_per_frame);
    int64_t last = frames;
    const int64_t next_us = expected_us_;
    if (end_us_ != INT64_MAX && next_us > end_us_) {
      last = (int64_t)std::ceil((double)(end_us_ - pts_us) / us_per_frame);
      done_ = true;
    }
    first = std::min(first, frames);
    last = std::max(first, std::min(last, frames));
    s.first = first;
    s.last = last;
    if (last > first) {
      pos_us_ = pts_us + (int64_t)std::llround((double)last * us_per_frame);
    }
    return s;
  }

  // The range is covered: no later buffer is needed.
  bool done() const { return done_; }

 private:
  int64_t end_us_;
  int64_t pos_us_;  // where the audio produced so far ends
  int64_t expected_us_ = 0;  // where the previous buffer said it ended
  bool have_expected_ = false;
  bool done_ = false;
};

// How many read or decode errors in a row a decoder skips before it gives up:
// a damaged stretch is skipped, a stream that no longer delivers anything is
// an error. Any good buffer resets the count.
class ErrorBudget {
 public:
  explicit ErrorBudget(int max_consecutive) : max_(max_consecutive) {}
  // One more failure; true when it exceeded the budget (give up).
  bool failed() { return ++run_ > max_; }
  void succeeded() { run_ = 0; }

 private:
  int max_;
  int run_ = 0;
};

}  // namespace bhc

#endif  // BHC_TIMELINE_H
