# Microsoft Store listing (T19)

Partner Center > BlackholeCast > submission > Store listings, one per language (`ca`, `es-ES`, `en-US`):

- `description.txt`: Description (the Mac App Store text with "PC" for "Mac").
- `features.txt`: Product features, one per line (up to 20, 200 characters each).
- `short_description.txt`: Short description (recommended 270 characters or less).
- `keywords.txt`: Keywords, one per line (up to 7, 40 characters each, 21 words in total).
- Copyright and trademark info: `© 2026 BlackholeCast contributors`. Developed by: `BlackholeCast`.
- What's new in this version: empty for the first submission.

Screenshots: desktop, PNG, 1366 x 768 or larger, at least one (four recommended). `screenshots/<en-US|es-ES|ca>/NN-name.png`: the 8 screens of the other stores' listings, 1600 x 900 (16:9), of the real Windows app with the demo podcasts, taken by `tool/store-screenshots/run-windows.ps1 -Lang <en|es|ca>` (see `store/README.md`, "Windows screenshots"); upload them in that order.

The packages, age rating and submission options are described in `packaging/windows/README.md`.
