// Host unit test of src/bhc_timeline.h (positioning and clipping of decoded
// buffers by their own times, and the decoders' error budget).
//   c++ -std=c++17 -I../src test_timeline.cpp -o /tmp/test_timeline && /tmp/test_timeline
#include <cstdio>
#include <cstring>
#include <vector>

#include "bhc_timeline.h"

static int fails = 0;
static const double kUpf = 1000.0;  // 1 kHz: one frame is 1000 us, 1 ms

static void expect(const char* name, bool ok) {
  if (!ok) {
    std::printf("FAIL %s\n", name);
    fails++;
  }
}

// Runs buffers of `frames` at the given start times (ms) and returns the
// timeline of the output: what each output frame is, 'a'.. by buffer, '_' for
// silence.
static std::vector<char> run(int64_t start_ms, int64_t end_ms, const std::vector<int64_t>& pts_ms,
                             int64_t frames) {
  bhc::Timeline t(start_ms * 1000, end_ms < 0 ? INT64_MAX : end_ms * 1000);
  std::vector<char> out;
  char tag = 'a';
  for (int64_t p : pts_ms) {
    bhc::Timeline::Step s = t.add(p * 1000, frames, kUpf);
    out.insert(out.end(), (size_t)s.silence, '_');
    out.insert(out.end(), (size_t)(s.last - s.first), tag++);
    if (t.done()) break;
  }
  return out;
}

static std::vector<char> str(const char* s) { return std::vector<char>(s, s + std::strlen(s)); }

int main() {
  // Contiguous buffers of 10 frames, the whole stream.
  expect("contiguous", run(0, -1, {0, 10, 20}, 10) == str("aaaaaaaaaabbbbbbbbbbcccccccccc"));
  // Jitter inside the tolerance is neither a gap nor an overlap.
  expect("jitter later", run(0, -1, {0, 11, 21}, 10) == str("aaaaaaaaaabbbbbbbbbbcccccccccc"));
  expect("jitter earlier", run(0, -1, {0, 9, 19}, 10) == str("aaaaaaaaaabbbbbbbbbbcccccccccc"));
  // A 10 ms hole between the first and second buffer is silence, so the later
  // buffers stay where their times say.
  expect("gap filled with silence",
         run(0, -1, {0, 20, 30}, 10) == str("aaaaaaaaaa__________bbbbbbbbbbcccccccccc"));
  // Range [4, 22): leading frames cut, the end cut inside the third buffer.
  expect("range clipping", run(4, 22, {0, 10, 20}, 10) == str("aaaaaabbbbbbbbbbcc"));
  // A hole that covers the whole range is silence, not the audio after it.
  expect("gap over the range", run(30, 40, {0, 20, 40}, 10) == str("__________"));
  // The hole straddles the range start: silence only from the start.
  expect("gap across the start", run(12, 30, {0, 20}, 10) == str("________bbbbbbbbbb"));
  // The hole reaches past the end: silence is cut at the end and it is done.
  {
    bhc::Timeline t(0, 15000);
    auto s0 = t.add(0, 10, kUpf);
    auto s1 = t.add(40000, 10, kUpf);
    expect("gap past the end: first kept", s0.last - s0.first == 10);
    expect("gap past the end: silence to the end", s1.silence == 5 && s1.last == s1.first);
    expect("gap past the end: done", t.done());
    auto s2 = t.add(50000, 10, kUpf);
    expect("nothing after done", s2.silence == 0 && s2.last == s2.first);
  }
  // The stream starts after the range start: the beginning is silence.
  expect("late first buffer", run(0, -1, {8}, 10) == str("________aaaaaaaaaa"));
  // An overlap (a buffer starting before the end of the previous one) is not
  // played twice.
  expect("overlap", run(0, -1, {0, 2, 12}, 10) == str("aaaaaaaaaabbcccccccccc"));
  // A silly gap is positioned by time but not filled (no huge allocation).
  {
    bhc::Timeline t(0, INT64_MAX);
    t.add(0, 10, kUpf);
    auto s = t.add(100000LL * 1000000, 10, kUpf);
    expect("huge gap not filled", s.silence == 0 && s.last - s.first == 10);
  }
  // A seek that lands before the range start drops the leading frames.
  expect("seek landed early", run(25, 40, {10, 20, 30}, 10) == str("bbbbbcccccccccc"));
  // The error budget: N failures in a row are skipped, the next gives up; a good
  // buffer in between starts the count again.
  {
    bhc::ErrorBudget b(3);
    expect("budget 1", !b.failed());
    expect("budget 2", !b.failed());
    expect("budget 3", !b.failed());
    expect("budget exceeded", b.failed());
    bhc::ErrorBudget r(3);
    for (int round = 0; round < 10; round++) {
      r.failed();
      r.failed();
      r.failed();
      r.succeeded();
    }
    expect("a good buffer resets the budget", !r.failed());
    bhc::ErrorBudget zero(0);
    expect("no budget gives up at once", zero.failed());
  }
  std::printf(fails ? "FAIL %d\n" : "OK\n", fails);
  return fails ? 1 : 0;
}
