# On-device transcription study

Status: study only, no code (`odd/tasks/transcripts.md`, T3 / S6). Scope: episodes already downloaded, 30–180 min, languages en, es, ca. Output: time-stamped segments stored like our existing transcripts (D17, S14). Privacy: audio never leaves the device (S21).

Facts are cited. Items marked **[unverified]** were not confirmed from a source and need a device test.

## 1. Options

**Apple SpeechAnalyzer / SpeechTranscriber (iOS 26, macOS 26).**
- Apple's newer on-device engine. `analyzeSequence(from:)` reads a whole `AVAudioFile`, so file transcription is supported [1][2].
- The `audioTimeRange` result attribute gives time ranges for the text [3].
- Locales are installed on demand (`supportedLocales`), so a system model download is needed [4]. Whether `ca-ES` is listed is **[unverified]**.
- Needs iOS 26 or macOS 26. Our floor is iOS 16 / macOS 12, so it can only be an optional path with a fallback [4][5].

**Apple SFSpeechRecognizer (iOS 10+, macOS 10.15+).**
- `requiresOnDeviceRecognition` keeps audio on the device; Apple notes on-device results can be less accurate [6].
- One locale per recognizer, and a supported locale is not guaranteed to be available at a given moment [7].
- Catalan on-device support and file-length limits for on-device requests are **[unverified]**.

**Android SpeechRecognizer on-device (API 31+).**
- `createOnDeviceSpeechRecognizer()` is for live microphone input, with no documented file input; availability must be checked first [8]. Not usable for files.

**Android ML Kit GenAI speech recognition.**
- On-device, a basic mode on API 31+ and an advanced mode through Gemini Nano limited to listed devices [9].
- The advanced locale list includes Spanish (Spain) but not Catalan [9]. File input is **[unverified]**.

**whisper.cpp (MIT).**
- C/C++ port of OpenAI Whisper, offline, with Metal and Core ML paths on Apple silicon [10][11]; the Core ML encoder on the Neural Engine was reported more than 3× faster than CPU for the tiny model [11].
- Memory ranges from roughly 273 MB (tiny) to about 3.9 GB (large) per the project's table as summarised by third parties [12]; quantised files are smaller.
- Real-time factor for an hour of audio on an iPhone 13 Pro or a mid Redmi is **[unverified]**; the public benchmark list has older, partial phone figures only [13]. This is the main thing to measure.

**Flutter wrappers of whisper.cpp.**
- Several packages exist (`whisper_ggml`, `whisper_ggml_plus`, `flutter_whisper_ggml`) with file transcription on mobile and desktop [14][15][16]. Licences, upkeep and Core ML use are **[unverified]**; a thin FFI binding we own may be safer.

**Vosk (Apache-2.0).**
- Offline models per language; a small Catalan model of about 42 MB is listed under Apache-2.0 [17]. Accuracy on long, noisy podcast audio is **[unverified]**.

**sherpa-onnx (Apache-2.0 runtime).**
- Offline ASR for iOS, Android and desktop with Whisper, Moonshine and other models [18][19]. Multilingual Whisper models cover Spanish and Catalan [18].
- Model licences vary: the listed Spanish Moonshine model is non-commercial, so it is out [18][20].

## 2. Comparison

| Option | Platforms | File input | Catalan | Licence | Size | Notes |
|---|---|---|---|---|---|---|
| SpeechAnalyzer | iOS 26+, macOS 26+ | Yes [1] | [unverified] | Apple SDK | system-managed [4] | Needs a fallback |
| SFSpeechRecognizer | iOS 10+, macOS 10.15+ | [unverified] | [unverified] | Apple SDK | system | Less accurate on-device [6] |
| Android SpeechRecognizer | API 31+ | No [8] | not listed | Android SDK | system | Live mic only |
| ML Kit GenAI | Android API 31+ | [unverified] | No [9] | ML Kit terms | system | Device-gated |
| whisper.cpp + Whisper | iOS, Android, desktop | Yes | multilingual models | MIT runtime [10] | tens of MB (tiny) and up [12] | Core ML / Metal on Apple |
| Flutter wrappers | iOS, Android, desktop | Yes [14] | via model | [unverified] | as whisper.cpp | Check licence and upkeep |
| Vosk | iOS, Android | Yes | small model [17] | Apache-2.0 | ~42 MB (ca small) | Accuracy [unverified] |
| sherpa-onnx | iOS, Android, desktop | Yes | via Whisper [18] | Apache-2.0 runtime | per model | Model licences vary [18][20] |

The licence of the Whisper weights must be confirmed at the primary source before shipping **[unverified]**.

## 3. Constraints to measure on device

- **Model download:** opt-in, never bundled; Wi-Fi by default; the download sends no episode data (S21).
- **RAM:** peak on iPhone 13 Pro and a mid Redmi with the chosen model; large models are out on phones.
- **Speed:** real-time factor for 30, 90 and 180 min episodes.
- **Battery and heat:** MVP runs only while the app is open and charging; measure temperature over a full run.
- **Background:** iOS `BGProcessingTask` and Android WorkManager with a foreground service have time and power limits; background work is a later phase **[unverified details]**.

## 4. Recommendation

- **One engine everywhere: whisper.cpp with a multilingual Whisper model** through a thin binding we audit. It covers en, es and ca, runs offline on iOS, Android and desktop, and the runtime is MIT. The model size (tiny, base or a quantised small) follows the device measurements.
- **Optional fast path on iOS 26+ / macOS 26+: SpeechAnalyzer**, only if Catalan is confirmed; no app-bundled model.
- **Not used:** Android SpeechRecognizer for files; non-commercial models such as the Spanish Moonshine model.
- **Vosk** only as a low-end fallback if its Catalan accuracy proves acceptable.

## 5. Phased plan

1. **Spike (no shipping code):** a harness that transcribes one downloaded file with whisper.cpp; record real-time factor, RAM and temperature on iPhone 13 Pro and a mid Redmi for tiny and base in en, es and ca; check SpeechAnalyzer's Catalan locale on iOS 26.
2. **MVP:** on demand for one downloaded episode, app open and charging, model downloaded by the user; output stored as a time-coded transcript beside the download, so the sheet and transcript search (D33) work unchanged.
3. **Later:** a background queue (`BGProcessingTask` / WorkManager), smaller models on low-end devices, automatic transcription of new downloads while charging on Wi-Fi.

## 6. Risks

- Catalan accuracy on small models may be poor; measure on real podcasts.
- Long episodes may exceed a phone's thermal budget; the job must pause and resume.
- Background limits may shrink the later phase.
- Model licences differ from runtime licences; check each model.
- Wrapper packages may be unmaintained; an own binding costs more work.
- Apple's engines may not list Catalan; do not promise it until verified.
- App and model size; keep models opt-in.

## Sources

1. WWDC25 session 277, SpeechAnalyzer: https://developer.apple.com/videos/play/wwdc2025/277/
2. `SpeechAnalyzer.analyzeSequence(from:)` (mirror of Apple docs): https://apple-docs.everest.mt/docs/speech/speechanalyzer/analyzesequence(from:)/
3. `audioTimeRange`: https://developer.apple.com/documentation/speech/speechtranscriber/resultattributeoption/audiotimerange
4. `SpeechTranscriber.supportedLocales`: https://developer.apple.com/documentation/speech/speechtranscriber/supportedlocales
5. SpeechAnalyzer usage notes (third party): https://7minai.com/how-to-use-apple-speechanalyzer/
6. `requiresOnDeviceRecognition`: https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition
7. `SFSpeechRecognizer.supportedLocales()`: https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportedlocales()
8. Android `SpeechRecognizer`: https://developer.android.com/reference/android/speech/SpeechRecognizer.html
9. ML Kit GenAI speech recognition: https://developers.google.com/ml-kit/genai/speech-recognition/android
10. whisper.cpp: https://github.com/ggml-org/whisper.cpp/
11. whisper.cpp Core ML support, PR #566: https://github.com/ggerganov/whisper.cpp/pull/566
12. whisper.cpp model sizes (third-party summaries): https://whisperjot.com/whisper/whisper-cpp/ and https://www.promptquorum.com/power-local-llm/whisper-cpp-review
13. whisper.cpp benchmarks, issue #89: https://github.com/ggml-org/whisper.cpp/issues/89
14. `whisper_ggml_plus`: https://pub.dev/packages/whisper_ggml_plus
15. `whisper_ggml`: https://pub.dev/packages/whisper_ggml
16. `flutter_whisper_ggml`: https://pub.dev/packages/flutter_whisper_ggml
17. Vosk models: https://github.com/alphacep/vosk-space/blob/master/models.md
18. sherpa-onnx: https://github.com/k2-fsa/sherpa-onnx and https://k2-fsa.github.io/sherpa/onnx/
19. sherpa-onnx pretrained models: https://github.com/k2-fsa/sherpa/blob/master/docs/source/onnx/pretrained_models/index.rst
20. Moonshine licence: https://github.com/moonshine-ai/moonshine/blob/main/docs/license.md
