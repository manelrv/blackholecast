# Desktop Windows and Linux: research report

Status: study for D22 phase 2 (Windows and Linux), 2026-12-02, at main a9ff116. Items marked **(verify)** are not confirmed yet; decisions follow in `docs/product-spec.md`. Items marked **(verify)** come from memory or an unfetched source; the rest was read in the repo or in a search result.

## 1. Current state

### 1.1 What the macOS app does

macOS is the only desktop target built so far (T3a–T3d in `docs/architecture.md:716`).

- **Build and sandbox**: `app/macos/` with Swift Package Manager plugins, `MACOSX_DEPLOYMENT_TARGET 12.0`, ad hoc signing, App Sandbox on, `network.client` and `files.user-selected.read-write` (`docs/architecture.md:720-726`).
- **Window**: `app/macos/Runner/MainFlutterWindow.swift`. Title hidden, transparent title bar, content under the traffic lights, minimum content 360×480, frame kept by AppKit autosave. Channel `blackholecast/window` covers `setPlayerOnly`, `setAlwaysOnTop`, `startDrag`, `zoom` (`MainFlutterWindow.swift:1-60`). Login item channel `blackholecast/login_item` uses `SMAppService.mainApp` (`MainFlutterWindow.swift:86-115`).
- **Dart side**: `app/lib/domain/desktop_window.dart:12-30` (abstract `DesktopWindow`). Provider override only when `desktopWindow` is true: `app/lib/app/bootstrap.dart:373-374`.
- **Menu bar and shortcuts**: `app/lib/app/desktop_menu_bar.dart:13-21`, a Flutter `PlatformMenuBar` (native `NSMenu`) gated on `menuBar`. Shortcuts: Space play/pause, ←/→ seek, ⌘← restart, ⌘→ next, ⌘⇧M player-only, ⌘1… for destinations, ⌘F search, ⌘, settings. Labels in `app/l10n/arb/app_en.arb:3035-3075`.
- **Shell**: `AppShell` with compact (bottom bar), medium (rail), expanded/large (sidebar, now-playing column). Breakpoints 600/840/1200 dp (`docs/architecture.md:88`, `ui/shell/window_size.dart`). This is cross-platform and already works on any width.
- **Player-only mode**: window shrinks to 360×600, optional keep-on-top (`docs/architecture.md:82`).
- **Open at login**: `SMAppService.mainApp`, shown only where the OS has it (`app/lib/state/auto_transcription.dart:436-485`; `ui/settings/transcription_settings_section.dart:59`).
- **Automatic transcription (D35)**: Mac downloads audio of new episodes of chosen podcasts, transcribes, deletes audio (`docs/product-spec.md:49`; `auto_transcription.dart`). Gated by `PlatformServices.autoTranscription` (macOS only).

### 1.2 Runner folders

- `app/windows/` and `app/linux/` **do not exist**. Only `app/macos/` and the mobile folders exist. Adding desktop needs `flutter create --platforms=windows,linux .` (or equivalent), then the platform-specific code below.

### 1.3 PlatformServices: flags on Windows and Linux

`app/lib/app/platform_services.dart:111-124` (`platformServicesFor`). Every flag is false on Windows and Linux:

| Flag | Windows/Linux | Meaning |
|---|---|---|
| nativeAudioEngine | false | iOS only |
| androidEffects | false | Android only |
| backgroundRefresh | false | workmanager (iOS/Android) |
| quickActions | false | |
| appIntents | false | |
| windowControls | false | iOS |
| homeWidget | false | Android |
| desktopWindow | false | macOS only |
| menuBar | false | macOS only |
| unifiedTitleBar | false | macOS only |
| onDeviceTranscription | false | iOS, Android, macOS |
| autoTranscription | false | macOS only |

The sync API already accepts `windows` and `linux` (`platform_services.dart:127-135`), and the transcript origin model knows both (`state/auto_transcription.dart:109-119`).

Thermal: `app/lib/data/transcription/platform_thermal_monitor.dart:29-34` returns `unknown` on Linux and Windows. That is the correct default: no thermal pause is needed on a PC unless we add one.

### 1.4 Plugin status on Windows and Linux

From `app/pubspec.yaml` and `app/packages/*/pubspec.yaml`.

| Plugin | Role | Win / Linux status |
|---|---|---|
| `just_audio` 0.10.6 (patched Android via `third_party/just_audio`) | playback | Core is mobile-focused. `just_audio_windows` 0.2.4 exists (WinRT MediaPlayer; read from URL/file/asset) — **Windows only**. Linux: no verified package; `just_audio_media_kit` is a candidate **(verify)**. |
| `audio_service` 0.18.19 | media session, lock screen | Says it supports Android, iOS, web and **Linux via `audio_service_mpris`** (pub.dev snippet). Windows: `audio_service_win` 0.1.0 (SMTC, published 2025-08) — new, verify maturity. |
| `audio_session` 0.2.4 | audio focus | Mobile-centric; likely no-op on desktop **(verify)**. |
| `blackholecast_audio_engine` (silence trim, voice boost) | DSP | **iOS only** (`packages/blackholecast_audio_engine/pubspec.yaml:15-18`); Swift DSP in `dsp/Sources/BlackholeCastDSP`. Needs a C++ or Dart port for desktop. |
| `flutter_secure_storage` 11.2.0 | feed logins, session | Windows: Credential Manager, build needs VS Build Tools C++ ATL. Linux: libsecret, needs a Secret Service keyring (GNOME Keyring / KDE Wallet) at runtime **(snippet from pub.dev docs)**. Default options in `app/lib/data/credentials/keychain_storage.dart:13-16` (macOS-specific options only). |
| `path_provider` | paths | Supported on all desktop. |
| `flutter_local_notifications` 23.0.3 | new-episode notice | Desktop support exists; Linux needs libnotify/DBus, Windows toast **(verify)**. Only used by background refresh today. |
| `background_downloader` 9.6.6 | downloads | Mobile-first **(verify desktop)**. Desktop downloads may need a Dart fallback. |
| `url_launcher` | links | All desktop. |
| `share_plus` 13.x | share | Windows yes; Linux partial **(verify)**. |
| `file_picker` 13.4 | OPML import/export | Windows and Linux supported **(verify)**. |
| `drift` / `drift_flutter` / sqlite | DB and FTS5 | Desktop uses native SQLite; FTS5 is in use (`app/lib/data/database/app_database.g.dart:413`, `episode_search.drift`). Confirm the sqlite3 build on Windows/Linux has FTS5 **(verify)**. |
| `cached_network_image` / `flutter_cache_manager` | covers | Cache DB uses sqflite (`docs/architecture.md:86-87`). sqflite has no native Windows/Linux; needs `sqflite_common_ffi` **(verify; likely a real blocker)**. |
| `connectivity_plus` 7.x | network type | Windows and Linux implementations exist **(verify)**. |
| `workmanager` 0.10.10 | background refresh | Android/iOS only. Desktop refresh needs a different mechanism (in-app timer, or a background process). |
| `quick_actions` | shortcuts | Android/iOS only. Jump lists / dock actions need a separate plugin. |
| `home_widget` | widgets | Android only. |
| `whisper_engine` | on-device STT | FFI, but `pubspec.yaml` declares only android, ios, macos. See §2. |
| `image`, `xml`, `http`, `crypto`, `intl`, `rxdart`, `json_annotation` | pure Dart | OK. |
| Tray | — | No plugin in pubspec. Candidates `tray_manager` / `system_tray` **(verify)**. |
| Media keys / SMTC / MPRIS | — | Via `audio_service_win` (SMTC) and `audio_service_mpris` (MPRIS), as above. |

### 1.5 Keyboard and window conventions gap

- `app/lib/domain/shortcuts.dart` covers OS shortcut entries (mobile).
- Desktop shortcuts live only in `desktop_menu_bar.dart`, and use `Cmd`. Windows and Linux need `Ctrl` mappings and, on Windows, a window-level shortcut layer (`CallbackShortcuts`/`Shortcuts` in Flutter), since there is no menu bar. Labels already exist in ARB files.

## 2. On-device transcription on desktop

### 2.1 Current engine

- Pinned whisper.cpp v1.9.6 (`docs/product-spec.md:48`), vendored at `app/packages/whisper_engine/third_party/whisper.cpp/`, with `VENDORED.md`.
- Build: `darwin/whisper_engine/Package.swift` (Metal, Apple) and `android/CMakeLists.txt:3-18` (CPU, arm64 flags `armv8.2-a+fp16+dotprod`, `GGML_USE_CPU`, `GGML_USE_LLAMAFILE`). Metal is Apple-only (`CMakeLists.txt:3`).
- Decoders: `src/bhc_decode_apple.m` (AVFoundation) and `src/bhc_decode_android.cpp` (NDK MediaExtractor + MediaCodec). The interface is `src/bhc_decode.h:1-2`.
- Resampler: `src/bhc_resample.c`. C API: `src/bhc_whisper.h`. Dart: `lib/src/native_backend.dart`.
- Tool: `tool/native_smoke.sh` builds the host dylib with Metal (macOS only), not in CI.

### 2.2 What a Windows and Linux build needs

**Build system.** whisper.cpp is CMake-based upstream. The vendoring script removes the CPU-specific CMake and Metal bits (`tool/vendor_whisper_cpp.sh:70-74`), so the desktop build needs its own `CMakeLists.txt` (like `android/CMakeLists.txt`) and a Flutter `plugin` entry for `windows` and `linux` (`ffiPlugin: true`) in `pubspec.yaml`. Flutter builds CMake projects on both platforms natively.

**Windows.**
- MSVC (Visual Studio 2022 C++ workload) and CMake.
- CPU backend: AVX2 is the x86 baseline. Enable `GGML_AVX2`, `GGML_FMA`, `GGML_F16C`. Keep a generic fallback if the user's CPU lacks AVX2 (old Atom, some VMs).
- Vulkan backend (`GGML_VULKAN`) needs the Vulkan SDK at build time. CUDA needs the CUDA toolkit and NVIDIA-specific packaging; not worth it for the first slice.
- Audio decoding: no `MediaCodec`. Options:
  1. Media Foundation (`IMFSourceReader`, built into Windows 10+). Decodes MP3, AAC/M4A and WAV; Ogg/Opus is not guaranteed. Our `AVFoundation` decoder is the model.
  2. A bundled decoder (minimp3 for MP3, dr_libs for WAV/FLAC, libopus/libopusfile for Opus, or FFmpeg as a DLL). Only portable path for Ogg/Opus; adds licence review (LGPL for FFmpeg if dynamic).
- Recommend: Media Foundation for the first slice (no new dependency), with Opus left as a known limit (the same as today on Apple).

**Linux.**
- GCC or Clang, CMake, pkg-config.
- CPU backend with AVX2 (x86-64) or NEON (arm64). The ARM64 build target is what our own CI runs on (`.github/workflows/ci.yml`).
- Vulkan: `libvulkan-dev` and the `glslc` compiler at build time; runtime needs a Vulkan ICD (Mesa). CUDA optional.
- Audio decoding: FFmpeg (libavformat/libavcodec, LGPL dynamic) or GStreamer. The FFmpeg route also covers Opus and Ogg; it must ship as a `.so` next to the bundle, or be a system dependency (bad for Flatpak). Decide the packaging route first (§4).

### 2.3 Expected speed (cite)

whisper.cpp's own benchmark issue collects encoder times per CPU and GPU (`github.com/ggml-org/whisper.cpp/issues/89`; `…/releases/tag/v1.7.0`; `…/discussions/2995`). From the release notes: Ryzen 9 5950X + RTX 2060 with AVX2 CUDA, base model, encoder 10.20 s (Flash Attention on, 1 thread-group per the table). CPU-only rows are in the same thread but I did not extract them, so **I cannot quote a CPU-only real-time factor yet**. Action: pull the CPU rows from issue #89 before the spec quotes any number. For planning, measure the existing Mac and iPhone numbers (`docs/architecture.md:330-360`) on a mid-range Windows laptop; a Ryzen 5 or Intel i5 with AVX2 and no GPU is the reference.

## 3. Automatic transcription on a PC

What the Mac queue needs (see `state/auto_transcription.dart`, `docs/architecture.md:247`):
1. The app is open (today's limit for auto downloads too: `architecture.md:247`). The same applies on Windows and Linux unless we add a background process.
2. A login-item equivalent for "Open BlackholeCast when I sign in" (`auto_transcription.dart:436-485`):
   - Windows: `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` value (simplest, unpackaged), or an MSIX `StartupTask` if we ship MSIX **(from memory; verify against Microsoft Learn)**.
   - Linux: `~/.config/autostart/<app>.desktop` (XDG autostart). Under Flatpak it is done through the Background portal **(verify)**.
3. `PlatformServices.autoTranscription` true on Windows and Linux; the queue code (`auto_transcription.dart:119`) already treats them as `DesktopKind.computer`.
4. A PC that is always on, plugged in, and runs the queue. The thermal pause is off on PCs (`platform_thermal_monitor.dart`).
5. Sync: transcripts already sync by `originPlatform` (`auto_transcription.dart:427`), so a PC transcript will show as "your computer".

## 4. Packaging and distribution

### 4.1 Windows

- **Microsoft Store (MSIX)**: individual developer account now free (verified: Microsoft Learn `whats-new-individual-developer`, 2026). Store re-signs the MSIX, so no SmartScreen warnings and no own certificate needed (verified: Microsoft Learn code-signing options).
- **Direct download**: Inno Setup or NSIS installer, or MSIX sideload. Needs a code-signing certificate. **Azure Artifact Signing** (formerly Trusted Signing) is $9.99/month for 5,000 signatures or $99.99/month for 100,000, plus $0.005 per extra signature; cheapest plan $119.88/year (verified: Azure pricing page as of Nov 2026). Individual sign-up is restricted to certain countries (snippet truncated; verify our eligibility). SmartScreen reputation builds over time even with a signed binary; unsigned binaries warn.
- **winget**: manifest pointing to the installer; free. Requires a signed installer in practice.
- Recommend: Store first (free, no SmartScreen, auto-update by the Store). Direct download later with Artifact Signing.

### 4.2 Linux

- **Flathub** (best sandbox and update story). Audio needs `--socket=pulseaudio` (broad; also allows recording; verified Flatpak docs). Keyring via the Secret Service portal or libsecret in the runtime. Background and autostart via the portal.
- **Snap**: Flutter Snapcraft extension has documented limits (Snapcraft 7 or earlier, `core18`) (verified).
- **AppImage**: single file, not sandboxed (verified, flutterdigest). Easiest for a first release, no store.
- **.deb / .rpm**: needs maintenance per distro; skip for now.
- Auto-update: Flathub handles it. AppImage needs `AppImageUpdate` or a custom check.

### 4.3 Auto-update summary

| Channel | Update |
|---|---|
| Microsoft Store | automatic |
| Winget / direct installer | manual, or a custom check (Velopack, Squirrel-like) — not evaluated |
| Flathub | automatic |
| AppImage | manual or AppImageUpdate |

## 5. CI and build

- All CI runs on one self-hosted runner, Linux ARM64 in Coolify (`.github/workflows/ci.yml:1-15`). GitHub-hosted runners are not used. Flutter 3.50 is installed from master because Flutter publishes no Linux ARM64 archive (`ci.yml`, subosito setup). Tests: `flutter test --concurrency=4` (`ci.yml`, app-tests job).
- **Linux**: `flutter build linux` runs on the ARM64 runner. An arm64 bundle is what CI would produce; an x64 bundle needs an x64 host or emulation **(verify)**. Desktop tests: `flutter test` runs headless already; widget tests need no display. Integration tests (`integration_test/`) on Linux need `xvfb-run` plus GTK dev packages on the runner (`libgtk-3-dev`, `ninja-build`, `clang`, `cmake`, `pkg-config`, `libsecret-1-dev`, `libmpv` if media_kit used) **(verify package list)**.
- **Windows**: Flutter cannot cross-compile to Windows (Flutter desktop docs). Needs a Windows host: either a second self-hosted runner on a Windows machine or VM that joins the same Coolify/GitHub setup, or a manual build on the maintainer's PC (like the Swift DSP check, `tool/check_swift.sh`). Recommend a Windows VM as a self-hosted runner if the budget allows; otherwise a documented manual build.
- **macOS**: `tool/check_swift.sh` and `native_smoke.sh` remain local.
- Not verified: whether the Coolify runner image can host a Linux desktop build (GTK headers) without changes.

## 6. UI and UX differences from macOS

- **Title bar and window controls**: Windows caption buttons on the right (min, max, close). Linux depends on the desktop: GTK client-side decorations via Flutter's Linux embedder, or the system title bar. The macOS unified title bar (`unifiedTitleBar`) does not apply; use the standard frame on Windows and Linux first.
- **Menu bar**: Windows has none. Use a hamburger in the shell header and a command palette (⌘K style, D32 already defines the panel). Linux GTK can show a menu bar via the embedder (`PlatformMenuBar` works on Linux with GTK), **(verify)**.
- **Tray icon**: optional on both; needs a plugin (not in pubspec). Used for quick play and minimise-to-tray. Not required for MVP.
- **Shortcuts**: Ctrl on Windows and Linux (⌘ → Ctrl), Space and arrows unchanged. Avoid Alt-F4 conflicts.
- **Fonts**: Space Grotesk is bundled (`app/assets/fonts/`), so the look is the same. Body font is "platform sans" (Segoe UI on Windows, system default on Linux); check line heights.
- **Scrollbars**: Windows and Linux show always-visible scrollbars on desktop; Flutter's `Scrollbar` must be styled in `bhc_theme.dart`.
- **High-DPI**: Windows scaling 125–200% is common; Flutter handles it, but check the minimum window size (360×480 on macOS).
- **Dark mode**: `ThemeMode.system` reads the OS setting on Windows (`AppsUseLightTheme`) and most Linux desktops (via GTK/portal). Dark first remains the design default (`docs/architecture.md:98`).

## 7. Risks, effort and recommendation

### 7.1 Effort per area

| Area | Effort | Notes |
|---|---|---|
| Runner folders, shell wiring, PlatformServices flags | S | Mostly flags and `desktopWindow`-style Dart wrappers. |
| Window and player-only mode (Windows, Linux) | M | Needs native channels equivalent to `MainFlutterWindow.swift`. |
| Playback (just_audio on Windows and Linux) + audio_service SMTC / MPRIS | M | Two platform packages to vet. |
| Replace sqflite cache on desktop (`sqflite_common_ffi` or a different cache) | M | Real risk; affects covers and possibly downloads. |
| Secure storage (libsecret; Credential Manager) | S | Plugin already supports both (verify). |
| Shortcuts (Ctrl), menu, command palette | M | Strings exist. |
| Tray (optional) | S–M | Only if wanted. |
| Background refresh on desktop | M–L | Needs a design: timer vs. service. |
| whisper.cpp build: Linux CPU | M | CMake + FFI plugin + decoder (FFmpeg or Media Foundation). |
| whisper.cpp build: Windows CPU + MF decoder | M–L | Including AVX2 gating and tests. |
| Vulkan backend (both) | M–L | Packaging and runtime checks. |
| DSP (silence trim, voice boost) port to desktop | L | Swift → C++ or Dart; currently iOS only. Shared C++ with whisper would help. |
| Auto-transcription on PC (run key / autostart + queue) | M | Queue code already exists. |
| Packaging: Flathub / Store / installer | M each | Signing and manifests. |
| CI: Linux desktop build and tests on existing runner | S–M | Xvfb integration test later. |
| CI: Windows runner | M | Needs hardware or VM. |

### 7.2 Risks

1. **sqflite and cover cache** on desktop: possible blocker for Windows and Linux; verify first.
2. **Audio decode gaps**: Media Foundation lacks guaranteed Opus; FFmpeg adds licence and packaging work.
3. **DSP port**: silence trimming and voice boost are native Swift today, so desktop playback features would lag.
4. **No CI for Windows**: we would ship untested binaries unless a Windows runner exists.
5. **Background work on desktop** is not designed (workmanager is mobile).
6. **D4 (licensing and monetisation) is open**: no store billing and no LICENSE file until closed (`AGENTS.md`). Store submission may need the decision first.
7. **Store and signing cost**: Store free; Artifact Signing about $120/year if we sign directly.
8. **whisper.cpp CPU speed on PCs**: unknown until measured; the spec must not promise a real-time factor yet.

### 7.3 Recommended first slice

**Linux first, then Windows.**

Reasons:
- The existing self-hosted Linux ARM64 runner can build and test the Linux target, so CI verifies every change. Windows has no CI host.
- Linux needs no signing cost, and Flathub gives sandboxing and updates.
- The Linux build exercises the hard parts (playback via MPRIS, libsecret, native whisper build, file access) and most of the Windows work reuses them.
- Windows then adds: Media Foundation decoder, SMTC, Credential Manager, Store packaging.

Concrete slice 1 (Linux, no whisper yet): runner folder, `PlatformServices` desktop flags for playback and window, `just_audio` + `audio_service_mpris`, libsecret credentials, shortcuts with Ctrl, Flathub manifest, CI job `flutter build linux` and `flutter test`.

Slice 2 (Linux whisper): `whisper_engine` Linux CMake (CPU AVX2 or NEON), FFmpeg or GStreamer decoder, `onDeviceTranscription` on Linux, measured speed.

Slice 3 (Windows): runner folder, just_audio_windows, audio_service_win, Credential Manager, Media Foundation decoder, Store MSIX.

Slice 4: automatic transcription on the PC (autostart, queue), then Vulkan on both.

## 8. Decisions for the maintainer

1. **Order**: Linux first (recommended) or Windows first (more users)?
2. **Distribution**: Microsoft Store only, or also a signed direct installer (≈ $120/year for Artifact Signing)? Flathub only, or also AppImage?
3. **Windows build host**: a Windows VM or PC as a self-hosted runner, or manual builds?
4. **Decoder**: Media Foundation (no new dependency, no Opus) or FFmpeg/GStreamer (Opus, licence and packaging cost)?
5. **Whisper GPU**: CPU only at first, or Vulkan from the start?
6. **DSP on desktop**: port silence trimming and voice boost to C++ (shared with whisper), or ship without them on desktop?
7. **Auto-transcription on PC**: is the PC allowed to be the transcriber for a Mac user, or does it run only when the app is open (today's limit)?
8. **Tray and background refresh**: required for v1.2, or later?
9. **Desktop minimum OS**: Windows 10 (22H2) or 11 only? Linux: which distros and glibc baseline?
10. **D4** must close before any Store submission or payment-related change (AGENTS.md).

## 9. Windows slice W1: what was found (2026-12-03, T10)

Built and run on a Windows 11 Pro ARM64 virtual machine (UTM, Flutter 3.50, VS 2022 Build Tools 17.14). Details of what was done are in `docs/architecture.md`, Windows; this section records what the study of 1.4 and 4.1 got right or wrong.

- **ARM64 is the constraint that picked the audio stack.** `just_audio_media_kit` has a Windows mode, but `media_kit_libs_windows_audio` 1.0.9 fetches `mpv-dev-x86_64-20230924` only (read in its `windows/CMakeLists.txt`): an x64 libmpv cannot load into an ARM64 process. `just_audio_windows` 0.2.4 (C++/WinRT over `MediaPlayer`) builds for ARM64 with the VS toolchain and plays URLs, seeks and changes speed (checked on the VM). Media Foundation has no guaranteed Opus or Ogg (section 7.2, risk 2): not verified on this slice.
- **SMTC works with `audio_service_win` 0.1.0** (a 0.1.0 package with one maintainer): a session with the episode title and the podcast shows in the system's media session list, and the play/pause media key pauses and resumes playback. `just_audio_windows` 0.2.4 does not claim SMTC any more, so the two do not fight.
- **Build prerequisite the study missed:** the ATL component of the VS Build Tools (per architecture). `flutter_secure_storage_windows` was known to need it (1.4); `flutter_local_notifications_windows` needs it too and cannot be left out of the build.
- **sqflite was not a Windows problem** for covers: the cover cache already used a JSON repository on desktop (`coverCacheRepoFor`); it works on Windows. The prebuilt `sqlite3.dll` from the `sqlite3` build hook exists for arm64.
- **Documents is the wrong folder on Windows.** `drift_flutter` puts the database in the user's Documents folder, which a person sees and OneDrive may sync; on Windows the database moves to the app data folder (Linux keeps `~/Documents` so existing databases stay; worth a look before Linux has real users).
- **The window.** Own Win32 runner code (`WM_NCCALCSIZE`, `WM_NCHITTEST`, `HTCAPTION` drag) instead of `window_manager` or `bitsdojo_window`: it reuses the `blackholecast/window` channel and adds no dependency. Windows 11's Snap Layouts flyout on the maximize button is the one thing it cannot do without giving up Flutter's button hover.
- **Packaging.** `msix` 3.18.0 builds an ARM64 MSIX (about 60 MB) and the VM installs it from an interactive session; over SSH, deployment fails with `0x80070005` in PLM. The package's own test certificate would be trusted as a root with a public key, so `packaging/windows/sideload-test.ps1` signs with a throwaway certificate from the user's store and trusts only its public part in `TrustedPeople`. The Store signs by itself (4.1): no certificate for the Store build.
- **No Windows CI** (7.2, risk 4) still holds: W1 was verified by hand on the VM and by `flutter analyze` and `flutter test` on the Mac.

## Sources

- Repo: `app/lib/app/platform_services.dart:111-135`; `app/lib/app/bootstrap.dart:137,373-374`; `app/lib/data/transcription/platform_thermal_monitor.dart:29-34`; `app/lib/state/auto_transcription.dart:109-119,427,436-485`; `app/lib/app/desktop_menu_bar.dart:13-21`; `app/macos/Runner/MainFlutterWindow.swift:1-115`; `app/packages/whisper_engine/pubspec.yaml`, `README.md`, `android/CMakeLists.txt`, `src/bhc_decode.h`; `app/packages/blackholecast_audio_engine/pubspec.yaml`; `.github/workflows/ci.yml`; `docs/architecture.md:82-98,247,330-360,716-727`; `docs/product-spec.md:15,36,45-49,110`.
- Web (search results read; pages not fetched in full):
  - whisper.cpp benchmark issue: https://github.com/ggml-org/whisper.cpp/issues/89
  - whisper.cpp v1.7.0: https://github.com/ggml-org/whisper.cpp/releases/tag/v1.7.0
  - whisper.cpp discussion 2995: https://github.com/ggml-org/whisper.cpp/discussions/2995
  - Microsoft code signing options: https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options
  - Azure Artifact Signing pricing: https://azure.microsoft.com/en-us/pricing/details/artifact-signing/
  - My-SSL comparison: https://my-ssl.com/learn/azure-trusted-signing-vs-code-signing-certificate
  - audio_service: https://pub.dev/packages/audio_service
  - audio_service_mpris: https://pub.dev/packages/audio_service_mpris
  - just_audio_windows: https://pub.dev/packages/just_audio_windows
  - audio_service_win: https://pub.dev/packages/audio_service_win
  - flutter_secure_storage docs: https://pub.dev/documentation/flutter_secure_storage/latest/
  - Flutter Linux build: https://docs.flutter.dev/platform-integration/linux/building
  - Flatpak sandbox permissions: https://docs.flatpak.org/en/latest/sandbox-permissions.html
  - Snapcraft Flutter extension: https://ubuntu.com/docs/snapcraft/latest/reference/extensions/flutter-extension/
  - Microsoft Store individual developer (free): https://learn.microsoft.com/en-us/windows/apps/publish/whats-new-individual-developer