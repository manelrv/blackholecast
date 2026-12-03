// whisper.cpp binding: model load, chunk transcription, cancel (see bhc_whisper.h).
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#if defined(__ANDROID__)
#include <android/log.h>
#endif
#if defined(__linux__) && defined(__aarch64__)
#include <asm/hwcap.h>
#include <sys/auxv.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#if defined(_M_X64)
#include <intrin.h>
#endif
#endif

#include "bhc_decode.h"
#include "bhc_whisper.h"
#include "whisper.h"

extern "C" void bhc_set_error(char* buf, int len, const char* fmt, ...) {
  if (!buf || len <= 0) return;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, (size_t)len, fmt, ap);
  va_end(ap);
}

struct bhc_engine;

namespace {

// fopen for a UTF-8 path: the Windows C runtime reads narrow paths in the ANSI
// code page, which breaks a user name with accents.
FILE* fopen_utf8(const char* path, const char* mode) {
#if defined(_WIN32)
  int n = MultiByteToWideChar(CP_UTF8, 0, path, -1, nullptr, 0);
  if (n <= 0) return nullptr;
  std::wstring wide((size_t)n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, path, -1, &wide[0], n);
  std::wstring wmode;
  for (const char* m = mode; *m; m++) wmode.push_back((wchar_t)*m);
  return _wfopen(wide.c_str(), wmode.c_str());
#else
  return fopen(path, mode);
#endif
}

std::atomic<int> g_verbose{0};
std::once_flag g_log_once;

std::mutex g_last_error_mutex;
std::string g_last_error;  // the latest ggml/whisper error log line, for failure details

std::string last_error() {
  std::lock_guard<std::mutex> lock(g_last_error_mutex);
  return g_last_error;
}

void log_callback(enum ggml_log_level level, const char* text, void*) {
  if (level == GGML_LOG_LEVEL_ERROR && text) {
    std::lock_guard<std::mutex> lock(g_last_error_mutex);
    g_last_error = text;
    while (!g_last_error.empty() && (g_last_error.back() == '\n' || g_last_error.back() == ' ')) {
      g_last_error.pop_back();
    }
  }
  if (!g_verbose.load() && level != GGML_LOG_LEVEL_ERROR) return;
#if defined(__ANDROID__)
  __android_log_print(level == GGML_LOG_LEVEL_ERROR ? ANDROID_LOG_ERROR : ANDROID_LOG_INFO,
                      "whisper_engine", "%s", text);
#else
  fputs(text, stderr);
#endif
}

void install_logging() {
  std::call_once(g_log_once, [] {
    whisper_log_set(log_callback, nullptr);
    if (const char* env = getenv("BHC_WHISPER_LOG")) g_verbose.store(env[0] == '1');
  });
}

struct Segment {
  int64_t t0_ms;
  int64_t t1_ms;
  std::string text;
  float no_speech_prob;
};

std::mutex g_live_mutex;
std::set<bhc_engine*>* g_live = nullptr;  // never destroyed: used from an atexit handler
std::once_flag g_atexit_once;

void free_live_engines();

}  // namespace

struct bhc_engine {
  whisper_context* ctx = nullptr;
  // Read and written with __atomic builtins; decoders poll it too. It belongs to
  // the running operation: every bhc_transcribe sets it from scratch at its
  // start, so a cancel can never reach a later call.
  volatile int cancel = 0;
  volatile int closing = 0;  // the engine is being freed: every operation aborts
  int64_t current_op = 0;    // operation running under run_mutex (atomic builtins)
  int64_t cancelled_op = 0;  // latest operation a caller asked to cancel (atomic builtins)
  std::mutex run_mutex;  // one transcription at a time per engine
  bool gpu = false;
};

struct bhc_result {
  std::vector<Segment> segments;
};

extern "C" {

int bhc_api_version(void) { return BHC_API_VERSION; }

const char* bhc_whisper_version(void) {
  install_logging();
  return whisper_version();
}

const char* bhc_system_info(void) {
  install_logging();
  return whisper_print_system_info();
}

void bhc_set_verbose(int verbose) {
  install_logging();
  g_verbose.store(verbose != 0);
}

int bhc_engine_load(const char* model_path, int use_gpu, bhc_engine** out, char* err,
                    int err_len) {
  install_logging();
  if (!model_path || !*model_path || !out) {
    bhc_set_error(err, err_len, "model path is empty");
    return BHC_ERR_ARGUMENT;
  }
  *out = nullptr;
#if defined(__linux__) && defined(__aarch64__)
  // The native code is built for armv8.2-a with fp16 and dot product (see
  // android/CMakeLists.txt and linux/CMakeLists.txt); refuse to run on older
  // cores instead of crashing with SIGILL.
  unsigned long hwcap = getauxval(AT_HWCAP);
  if (!(hwcap & HWCAP_ASIMDDP) || !(hwcap & HWCAP_FPHP)) {
    bhc_set_error(err, err_len,
                  "this CPU lacks the ARMv8.2 fp16 and dot product instructions the engine needs");
    return BHC_ERR_CPU_UNSUPPORTED;
  }
#elif defined(__linux__) && defined(__x86_64__)
  // linux/CMakeLists.txt builds for x86-64-v3; refuse older CPUs the same way.
  __builtin_cpu_init();
  if (!__builtin_cpu_supports("avx2") || !__builtin_cpu_supports("fma") ||
      !__builtin_cpu_supports("f16c") || !__builtin_cpu_supports("bmi2")) {
    bhc_set_error(err, err_len,
                  "this CPU lacks the AVX2, FMA and F16C instructions the engine needs");
    return BHC_ERR_CPU_UNSUPPORTED;
  }
#elif defined(_WIN32) && defined(_M_ARM64)
  // windows/CMakeLists.txt builds for armv8.2-a with fp16 and dot product.
  // Windows reports the dot product (PF_ARM_V82_DP_INSTRUCTIONS_AVAILABLE) and
  // has no fp16 flag; every core with the first also has the second.
  if (!IsProcessorFeaturePresent(43)) {
    bhc_set_error(err, err_len,
                  "this CPU lacks the ARMv8.2 fp16 and dot product instructions the engine needs");
    return BHC_ERR_CPU_UNSUPPORTED;
  }
#elif defined(_WIN32) && defined(_M_X64)
  // windows/CMakeLists.txt builds for x86-64-v3: AVX2, FMA, F16C and BMI2, with
  // the operating system saving the AVX registers (XCR0 bits 1 and 2).
  {
    int regs[4];
    __cpuid(regs, 0);
    bool ok = regs[0] >= 7;
    if (ok) {
      __cpuid(regs, 1);
      const bool osxsave = (regs[2] & (1 << 27)) != 0;
      const bool avx = (regs[2] & (1 << 28)) != 0;
      const bool fma = (regs[2] & (1 << 12)) != 0;
      const bool f16c = (regs[2] & (1 << 29)) != 0;
      ok = osxsave && avx && fma && f16c && (_xgetbv(0) & 6) == 6;
    }
    if (ok) {
      __cpuidex(regs, 7, 0);
      ok = (regs[1] & (1 << 5)) != 0 && (regs[1] & (1 << 8)) != 0;  // AVX2, BMI2
    }
    if (!ok) {
      bhc_set_error(err, err_len,
                    "this CPU lacks the AVX2, FMA and F16C instructions the engine needs");
      return BHC_ERR_CPU_UNSUPPORTED;
    }
  }
#endif
  FILE* f = fopen_utf8(model_path, "rb");
  if (!f) {
    bhc_set_error(err, err_len, "cannot open model file: %s", model_path);
    return BHC_ERR_MODEL;
  }
  fclose(f);

  whisper_context_params cparams = whisper_context_default_params();
#if defined(__APPLE__)
  cparams.use_gpu = use_gpu != 0;
#else
  cparams.use_gpu = false;
  (void)use_gpu;
#endif
  whisper_context* ctx = whisper_init_from_file_with_params(model_path, cparams);
  if (!ctx) {
    bhc_set_error(err, err_len, "whisper.cpp could not load the model (invalid or truncated file?)");
    return BHC_ERR_MODEL;
  }
  bhc_engine* e = new bhc_engine();
  e->ctx = ctx;
#if defined(__APPLE__)
  e->gpu = cparams.use_gpu;
#endif
  {
    std::lock_guard<std::mutex> lock(g_live_mutex);
    if (!g_live) g_live = new std::set<bhc_engine*>();
    g_live->insert(e);
  }
  // ggml-metal asserts, in a static destructor, that every Metal resource was
  // released before exit (macOS quitting with a model loaded would abort).
  // Registered after the backend's statics exist, so it runs before their
  // destructors: it frees the engines still loaded.
  std::call_once(g_atexit_once, [] { atexit(free_live_engines); });
  *out = e;
  return BHC_OK;
}

void bhc_engine_free(bhc_engine* e) {
  if (!e) return;
  {
    std::lock_guard<std::mutex> lock(g_live_mutex);
    if (g_live) g_live->erase(e);
  }
  // Wait for a running transcription (the caller cancels first) before freeing.
  __atomic_store_n(&e->closing, 1, __ATOMIC_SEQ_CST);
  __atomic_store_n(&e->cancel, 1, __ATOMIC_SEQ_CST);
  {
    std::lock_guard<std::mutex> lock(e->run_mutex);
    whisper_free(e->ctx);
  }
  delete e;
}

void bhc_engine_cancel(bhc_engine* e, int64_t op_id) {
  if (!e || op_id == 0) return;
  // Record the request first, then look at the running operation: whichever of
  // this and the start of bhc_transcribe comes second sees the other, so the
  // cancel lands even when it is issued just before the call begins.
  __atomic_store_n(&e->cancelled_op, op_id, __ATOMIC_SEQ_CST);
  if (__atomic_load_n(&e->current_op, __ATOMIC_SEQ_CST) == op_id) {
    __atomic_store_n(&e->cancel, 1, __ATOMIC_SEQ_CST);
  }
}

int bhc_engine_uses_gpu(const bhc_engine* e) { return e && e->gpu ? 1 : 0; }

namespace {
void free_live_engines() {
  std::set<bhc_engine*> engines;
  {
    std::lock_guard<std::mutex> lock(g_live_mutex);
    if (g_live) engines.swap(*g_live);
  }
  for (bhc_engine* e : engines) {
    __atomic_store_n(&e->closing, 1, __ATOMIC_SEQ_CST);
    __atomic_store_n(&e->cancel, 1, __ATOMIC_SEQ_CST);
    {
      std::lock_guard<std::mutex> lock(e->run_mutex);
      whisper_free(e->ctx);
    }
    delete e;
  }
}

struct ProgressCtx {
  bhc_progress_fn fn;
  void* user;
  std::thread::id thread;
  int last;
};

void on_progress(whisper_context*, whisper_state*, int progress, void* user) {
  auto* p = static_cast<ProgressCtx*>(user);
  // Dart's isolate-local callback may only run on the thread that called in.
  if (!p->fn || std::this_thread::get_id() != p->thread || progress == p->last) return;
  p->last = progress;
  p->fn(progress, p->user);
}
}  // namespace

int bhc_transcribe(bhc_engine* e, int64_t op_id, const char* audio_path, int64_t start_ms, int64_t end_ms,
                   const char* language, int n_threads, const char* vad_model_path,
                   bhc_progress_fn progress, void* progress_user, bhc_result** out, char* err,
                   int err_len) {
  if (!e || !audio_path || !out) {
    bhc_set_error(err, err_len, "invalid argument");
    return BHC_ERR_ARGUMENT;
  }
  *out = nullptr;
  if (!language || !*language || whisper_lang_id(language) < 0) {
    bhc_set_error(err, err_len, "unsupported language: '%s'", language ? language : "");
    return BHC_ERR_ARGUMENT;
  }
  if (start_ms < 0 || (end_ms >= 0 && end_ms < start_ms)) {
    bhc_set_error(err, err_len, "invalid range %lld..%lld ms", (long long)start_ms,
                  (long long)end_ms);
    return BHC_ERR_ARGUMENT;
  }
  if (vad_model_path && *vad_model_path) {
    FILE* f = fopen_utf8(vad_model_path, "rb");
    if (!f) {
      // The spike plugin ignored an unresolved VAD model path silently; fail loudly.
      bhc_set_error(err, err_len, "cannot open VAD model: %s", vad_model_path);
      return BHC_ERR_ARGUMENT;
    }
    fclose(f);
  }

  std::unique_lock<std::mutex> lock(e->run_mutex, std::try_to_lock);
  if (!lock.owns_lock()) {
    bhc_set_error(err, err_len, "the engine is already transcribing");
    return BHC_ERR_BUSY;
  }
  // The flag starts from this operation's own state, whatever an earlier call
  // (finished, failed or returned early) left behind. Reset it BEFORE
  // publishing the operation, then re-check: a cancel that sees current_op
  // sets the flag after the reset, and one that ran earlier is caught by the
  // cancelled_op check, so no cancel for this operation is ever overwritten.
  __atomic_store_n(&e->cancel, __atomic_load_n(&e->closing, __ATOMIC_SEQ_CST) ? 1 : 0,
                   __ATOMIC_SEQ_CST);
  __atomic_store_n(&e->current_op, op_id, __ATOMIC_SEQ_CST);
  if (op_id != 0 && __atomic_load_n(&e->cancelled_op, __ATOMIC_SEQ_CST) == op_id) {
    __atomic_store_n(&e->cancel, 1, __ATOMIC_SEQ_CST);
  }
  struct EndOp {
    bhc_engine* e;
    ~EndOp() { __atomic_store_n(&e->current_op, 0, __ATOMIC_SEQ_CST); }
  } end_op{e};

  {
    std::lock_guard<std::mutex> l(g_last_error_mutex);
    g_last_error.clear();  // so a failure never reports an older chunk's error
  }
  bhc_result* result = new bhc_result();
  if (end_ms == start_ms) {
    *out = result;
    return BHC_OK;
  }

  float* samples = nullptr;
  int64_t count = 0;
  int rc = bhc_decode_pcm16k(audio_path, start_ms, end_ms, &e->cancel, &samples, &count, err,
                             err_len);
  if (rc != BHC_OK) {
    delete result;
    return rc;
  }
  if (__atomic_load_n(&e->cancel, __ATOMIC_SEQ_CST)) {
    bhc_free(samples);
    delete result;
    return BHC_ERR_CANCELLED;
  }

  // whisper.cpp ignores inputs shorter than 100 ms of 10 ms frames and works
  // best with at least a second; pad short tails with silence (segment times
  // are clamped to the range by the caller).
  const int64_t min_samples = 16000 + 1600;
  std::vector<float> padded;
  const float* data = samples;
  if (count < min_samples) {
    padded.assign((size_t)min_samples, 0.0f);
    if (count > 0) memcpy(padded.data(), samples, (size_t)count * sizeof(float));
    data = padded.data();
    count = min_samples;
  }

  whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  p.n_threads = n_threads > 0 ? n_threads : std::min(4, (int)std::thread::hardware_concurrency());
  p.language = language;
  p.detect_language = false;
  p.translate = false;
  // S8: no conditioning on previous text, so one hallucinated window cannot
  // poison the next ones, and no past-text prompt at all.
  p.no_context = true;
  p.n_max_text_ctx = 0;
  p.single_segment = false;
  p.no_timestamps = false;
  p.token_timestamps = false;
  // Temperature fallback and the repetition / low-confidence safeguards at
  // whisper.cpp's defaults (OpenAI's values), written out so they are explicit.
  p.temperature = 0.0f;
  p.temperature_inc = 0.2f;
  p.entropy_thold = 2.4f;
  p.logprob_thold = -1.0f;
  p.no_speech_thold = 0.6f;
  p.suppress_blank = true;
  p.suppress_nst = true;  // suppress non-speech tokens (music notes, brackets...)
  p.print_progress = false;
  p.print_realtime = false;
  p.print_timestamps = false;
  p.print_special = false;
  p.vad = vad_model_path && *vad_model_path;
  p.vad_model_path = p.vad ? vad_model_path : nullptr;

  ProgressCtx pc{progress, progress_user, std::this_thread::get_id(), -1};
  p.progress_callback = on_progress;
  p.progress_callback_user_data = &pc;
  p.abort_callback = [](void* u) {
    return __atomic_load_n(static_cast<volatile int*>(u), __ATOMIC_SEQ_CST) != 0;
  };
  p.abort_callback_user_data = (void*)&e->cancel;

  int wrc = whisper_full(e->ctx, p, data, (int)count);
  bhc_free(samples);

  if (__atomic_load_n(&e->cancel, __ATOMIC_SEQ_CST)) {
    delete result;
    return BHC_ERR_CANCELLED;
  }
  if (wrc != 0) {
    delete result;
    // A GPU failure (e.g. a Metal command buffer aborted) is only in the log.
    bhc_set_error(err, err_len, "whisper_full failed (%d); last engine error: %s", wrc,
                  last_error().c_str());
    return BHC_ERR_ENGINE;
  }
  if (progress && pc.last < 100) progress(100, progress_user);

  int n = whisper_full_n_segments(e->ctx);
  for (int i = 0; i < n; i++) {
    const char* text = whisper_full_get_segment_text(e->ctx, i);
    Segment s;
    s.t0_ms = whisper_full_get_segment_t0(e->ctx, i) * 10;
    s.t1_ms = whisper_full_get_segment_t1(e->ctx, i) * 10;
    s.text = text ? text : "";
    s.no_speech_prob = whisper_full_get_segment_no_speech_prob(e->ctx, i);
    result->segments.push_back(std::move(s));
  }
  *out = result;
  return BHC_OK;
}

int bhc_result_count(const bhc_result* r) { return r ? (int)r->segments.size() : 0; }

int64_t bhc_result_t0_ms(const bhc_result* r, int i) { return r->segments.at((size_t)i).t0_ms; }

int64_t bhc_result_t1_ms(const bhc_result* r, int i) { return r->segments.at((size_t)i).t1_ms; }

const char* bhc_result_text(const bhc_result* r, int i) {
  return r->segments.at((size_t)i).text.c_str();
}

float bhc_result_no_speech_prob(const bhc_result* r, int i) {
  return r->segments.at((size_t)i).no_speech_prob;
}

void bhc_result_free(bhc_result* r) { delete r; }

int bhc_audio_duration_ms(const char* audio_path, int64_t* out_ms, char* err, int err_len) {
  if (!audio_path || !out_ms) {
    bhc_set_error(err, err_len, "invalid argument");
    return BHC_ERR_ARGUMENT;
  }
  return bhc_platform_duration_ms(audio_path, out_ms, err, err_len);
}

int bhc_decode_pcm16k(const char* audio_path, int64_t start_ms, int64_t end_ms,
                      const volatile int* cancel, float** out_samples, int64_t* out_count,
                      char* err, int err_len) {
  if (!audio_path || !out_samples || !out_count || start_ms < 0) {
    bhc_set_error(err, err_len, "invalid argument");
    return BHC_ERR_ARGUMENT;
  }
  return bhc_platform_decode(audio_path, start_ms, end_ms, cancel, out_samples, out_count, err,
                             err_len);
}

void bhc_free(void* ptr) { free(ptr); }

}  // extern "C"
