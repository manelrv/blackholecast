# Store listings

Text and graphics for the app store listings (T4 of the mobile launch), kept here so changes are reviewed like code.

- `google-play/<locale>/short_description.txt` (at most 80 characters) and `full_description.txt` (at most 4000), for `en-US` (default), `es-ES` and `ca`. Paste them into Play Console > Store presence > Main store listing.
- `google-play/icon-512.png`: the 512 px icon, downscaled from the opaque 1024 px master made by `tool/app-icon/icon.py`.
- `google-play/feature-graphic.png` (1024 x 500): rendered from `google-play/src/feature-graphic.html` by `python3 store/google-play/src/render.py`.

Every claim in the descriptions must be true of the released app; update them in the same change as the feature.
