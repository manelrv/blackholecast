# Store listings

Text and graphics for the app store listings (T4 of the mobile launch), kept here so changes are reviewed like code.

- `google-play/<locale>/short_description.txt` (at most 80 characters) and `full_description.txt` (at most 4000), for `en-US` (default), `es-ES` and `ca`. Paste them into Play Console > Store presence > Main store listing.
- `google-play/icon-512.png`: the 512 px icon, downscaled from the opaque 1024 px master made by `tool/app-icon/icon.py`.
- `google-play/feature-graphic.png` (1024 x 500): rendered from `google-play/src/feature-graphic.html` by `python3 store/google-play/src/render.py`.
- `google-play/screenshots/<en-US|es-ES|ca>/NN-name.png`: 8 phone screenshots per listing language, 1080 x 1920 (9:16), of the real app showing fictional podcasts we made (`tool/store-screenshots/demo/`). Regenerate on the Android emulator (AVD `bhc_api36`, started with `emulator -avd bhc_api36`) with `tool/store-screenshots/run.sh <en|es|ca>` (about 5 minutes per language; the first run also generates the demo content, about 2 minutes, needs macOS `say`, `ffmpeg` and Python Playwright). It sets the screen to 1080x1920 and the status bar to demo mode (restored at the end), serves the demo feeds on port 8765 (`PORT=<n>` if busy), runs `app/integration_test/store_screenshots_test.dart` with `flutter drive --profile` and copies the PNGs. The UI language is forced with `BlackholeCastApp(locale:)`; the emulator keeps its own system language, so only app text changes. The scripted data (folders, lists, notes) is in the test.

Every claim in the descriptions must be true of the released app; update them in the same change as the feature.

## App Store

- `app-store/<locale>/` for `en-US`, `es-ES` and `ca`: `name.txt` (at most 30 characters), `subtitle.txt` (30), `promotional_text.txt` (170), `description.txt` (4000; no Android-only features), `keywords.txt` (100, comma-separated, without words already in the name or subtitle), `support_url.txt`, `marketing_url.txt`, `privacy_url.txt`. Paste them into App Store Connect > the app > the version's localizations.
- Screenshots: `app-store/screenshots/<locale>/iphone-6.3/` (6.3-inch, 1206x2622: the "iPhone with Dynamic Island (medium screen)" size App Store Connect asks for), `.../iphone/` (6.9-inch, kept for other uses) and `.../ipad/` (13-inch), taken like the Google Play ones (see Screenshots). The iPhone Duo size is optional and not provided: the simulator's outer display draws its status bar over the app's side.
- macOS (D40): the Mac app is a platform of the same App Store Connect app (universal purchase). It needs its own version, Mac screenshots and the same review notes; the texts are shared with iOS except the description: `app-store/<locale>/description_mac.txt` is `description.txt` without what the Mac app lacks (silence trimming and voice boost, quick actions from the app icon) and with "Mac" for "phone". Keep both in step.

### App Store screenshots

`app-store/screenshots/<en-US|es-ES|ca>/<iphone|iphone-6.3|ipad|mac>/NN-name.png`: the same 8 screens and demo content as Google Play, taken on iOS simulators by `tool/store-screenshots/run-ios.sh <en|es|ca> <iphone|iphone-6.3|ipad>` (Mac: see `mac` below) (about 90 seconds per run, plus the demo content generation the first time, or when the last run used another base URL; needs Xcode, no physical device is touched).

- `iphone`: simulator "iPhone 17 Pro Max", 1320 x 2868 (6.9-inch). `ipad`: simulator "iPad Pro 13-inch (M5)", 2064 x 2752 (13-inch). With several simulators of that name, the oldest runtime is used; `SIMULATOR_UDID=<udid>` picks another one. The script boots it, sets the status bar to 9:41 / Wi-Fi / full battery (`simctl status_bar`, cleared at the end), serves the demo feeds at `http://localhost:8765` (`PORT=<n>` if busy; allowed by `NSAllowsLocalNetworking`), runs `app/integration_test/store_screenshots_test.dart` with `flutter drive` and takes each picture with `simctl io screenshot` when the test logs `SCREENSHOT <name>` (read from the simulator log, because `flutter drive` does not forward app logs on iOS).
- Simulators only run debug builds, so the test turns the debug ribbon off (`WidgetsApp.debugAllowBannerOverride`) and replaces the transcription model manager with the test fake (the real one trips a debug-only circular-provider assertion).
- On iPad the app uses its sidebar layout (13-inch portrait is the "expanded" size class); the same 8 screens are taken, navigating through the sidebar. The simulator draws the iPadOS window resize handle in the bottom-right corner; the screenshots keep it.
- `mac`: 2880 x 1800 (16:10), taken on this Mac by `tool/store-screenshots/run-macos.sh <en|es|ca>` (about 2 minutes per run). Keep the MacBook lid open and the mouse on its built-in display, and do not touch the window during the run. The script builds the app under its own bundle id (`com.blackholecast.app.screenshots`, ad-hoc signed through `XCODE_XCCONFIG_FILE`) and checks it before launching, so the run has its own sandbox container and never touches the installed app or its data. It places the window at 1440 x 900 pt on the built-in Retina display (the window frame autosave, passed as a launch argument), runs the same test with `flutter drive --profile -d macos` and takes the window alone (`screencapture -l`, no shadow) when the test logs `SCREENSHOT <name>`; it fails unless every picture is 2880 x 1800. The terminal needs Screen Recording permission, not Accessibility. Delete `~/Library/Containers/com.blackholecast.app.screenshots` when done.

### App Privacy answers (App Store Connect > App Privacy)

Must match the privacy policy (`site/privacy/`), `app/ios/Runner/PrivacyInfo.xcprivacy` and `app/macos/Runner/PrivacyInfo.xcprivacy`. The Google Play side is `google-play/data-safety.md`; both must match each other and `site/privacy/`.

- Tracking: **No** (no data is used to track users, no data brokers, no ads).
- Data collected (all **linked to the user** because they belong to the optional account, **not used for tracking**, purpose **App Functionality** only):
  - Contact Info > **Email Address** (sign-in and account).
  - User Content > **Other User Content** (bookmark notes, folder and smart list names, generated transcripts).
  - Usage Data > **Product Interaction** (subscriptions, playback progress, queue, history and listening statistics, synced).
  - Identifiers > **Device ID** (a random per-device identifier used to merge synced changes).
- Data collected, **not linked to the user**, not used for tracking, purpose **App Functionality** only: Search History > **Search History** (podcast and radio searches: the server keeps them only in memory for a few minutes, never on disk and not tied to an account or device, but they are collected, so declared).
- Not collected: audio, location, contacts, diagnostics, crash data, purchases.

## Crash reports and symbols (T17 of the launch fixes)

The app has no crash reporting service (S21); crashes reach us through the stores' own reports, so each upload must carry its symbols (details: `docs/architecture.md`, Crash visibility and symbols).

- **Google Play (Android vitals)**: R8 minification is on in release builds by default (Flutter Gradle plugin; the project does not override it), and Play deobfuscates Java and Kotlin frames with the mapping file inside the AAB. The release build type also has `debugSymbolLevel = "SYMBOL_TABLE"`, so the AAB carries the native symbol tables that are available (a prebuilt dependency library stripped before we got it may have none); no extra file to upload (`flutter build appbundle --release`). Check each upload: Play Console > the release > App bundle explorer > Downloads (native debug symbols and deobfuscation file). Crashes and ANRs: Quality > Android vitals > Crashes and ANRs.
- **App Store Connect (Xcode Organizer)**: archive with `flutter build ipa` and distribute from Xcode Organizer with "Upload your app's symbols" on, so the dSYMs go with the build. Crashes: Xcode > Window > Organizer > Crashes (and TestFlight feedback). Check the dSYMs of an archive: Organizer > Archives > the archive > Show in Finder > `dSYMs`; `dwarfdump --uuid` of `Runner.app.dSYM` must equal that of `Products/Applications/Runner.app/Runner`. Keep the `.xcarchive` of every uploaded build until the next release is live.
- Dart code is not obfuscated and has no split debug info, so Dart stack traces are readable as they are (this is separate from R8 for Java and Kotlin above).
- The privacy answers above do not change: the stores collect these reports themselves; the app only keeps a short local list of recent error kinds for "Report a problem", in the cache folder (not backed up, the OS may clear it).
