# Microsoft Store listing (T19)

Partner Center > BlackholeCast > submission > Store listings, one per language (`ca`, `es-ES`, `en-US`):

- `description.txt`: Description (the Mac App Store text with "PC" for "Mac", plus the Windows-only line about opening `.opml` files and share links and dropping files).
- `features.txt`: Product features, one per line (up to 20, 200 characters each).
- `short_description.txt`: Short description (recommended 270 characters or less).
- `keywords.txt`: Keywords, one per line (up to 7, 40 characters each, 21 words in total).
- Copyright and trademark info: `© 2026 BlackholeCast contributors`. Developed by: `BlackholeCast`.
- `whats_new.txt`: What's new in this version (at most 1500 characters). Empty for submission 1 (0.1.2.0, never published); the 1.0.0.0 text is the first public one.

Screenshots: desktop, PNG, 1366 x 768 or larger, at least one (four recommended). `screenshots/<en-US|es-ES|ca>/NN-name.png`: the 8 screens of the other stores' listings, 1600 x 900 (16:9), of the real Windows app with the demo podcasts, taken by `tool/store-screenshots/run-windows.ps1 -Lang <en|es|ca>` (see `store/README.md`, "Windows screenshots"); upload them in that order.

The packages, age rating and submission options are described in `packaging/windows/README.md`.
