# Store listings

Text and graphics for the app store listings (T4 of the mobile launch), kept here so changes are reviewed like code.

- `google-play/<locale>/short_description.txt` (at most 80 characters) and `full_description.txt` (at most 4000), for `en-US` (default), `es-ES` and `ca`. Paste them into Play Console > Store presence > Main store listing.
- `google-play/icon-512.png`: the 512 px icon, downscaled from the opaque 1024 px master made by `tool/app-icon/icon.py`.
- `google-play/feature-graphic.png` (1024 x 500): rendered from `google-play/src/feature-graphic.html` by `python3 store/google-play/src/render.py`.
- `google-play/screenshots/<en-US|es-ES|ca>/NN-name.png`: 8 phone screenshots per listing language, 1080 x 1920 (9:16), of the real app showing fictional podcasts we made (`tool/store-screenshots/demo/`). Regenerate on the Android emulator (AVD `bhc_api36`, started with `emulator -avd bhc_api36`) with `tool/store-screenshots/run.sh <en|es|ca>` (about 5 minutes per language; the first run also generates the demo content, about 2 minutes, needs macOS `say`, `ffmpeg` and Python Playwright). It sets the screen to 1080x1920 and the status bar to demo mode (restored at the end), serves the demo feeds on port 8765 (`PORT=<n>` if busy), runs `app/integration_test/store_screenshots_test.dart` with `flutter drive --profile` and copies the PNGs. The UI language is forced with `BlackholeCastApp(locale:)`; the emulator keeps its own system language, so only app text changes. The scripted data (folders, lists, notes) is in the test.

Every claim in the descriptions must be true of the released app; update them in the same change as the feature.

## App Store

- `app-store/<locale>/` for `en-US`, `es-ES` and `ca`: `name.txt` (at most 30 characters), `subtitle.txt` (30), `promotional_text.txt` (170), `description.txt` (4000; no Android-only features), `keywords.txt` (100, comma-separated, without words already in the name or subtitle), `support_url.txt`, `marketing_url.txt`, `privacy_url.txt`. Paste them into App Store Connect > the app > the version's localizations.
- Screenshots: `app-store/screenshots/<locale>/iphone/` (6.9-inch) and `.../ipad/` (13-inch), taken like the Google Play ones (see Screenshots).

### App Privacy answers (App Store Connect > App Privacy)

Must match the privacy policy (`site/privacy/`) and `app/ios/Runner/PrivacyInfo.xcprivacy`.

- Tracking: **No** (no data is used to track users, no data brokers, no ads).
- Data collected (all **linked to the user** because they belong to the optional account, **not used for tracking**, purpose **App Functionality** only):
  - Contact Info > **Email Address** (sign-in and account).
  - User Content > **Other User Content** (bookmark notes, folder and smart list names, generated transcripts).
  - Usage Data > **Product Interaction** (subscriptions, playback progress, queue, history and listening statistics, synced).
  - Identifiers > **Device ID** (a random per-device identifier used to merge synced changes).
- Not collected: search queries (sent to our server to answer them, never stored: processed only in real time), audio, location, contacts, diagnostics, crash data, purchases.
