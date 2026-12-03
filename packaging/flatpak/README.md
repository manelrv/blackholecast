# Flatpak (Flathub)

Packaging of BlackholeCast for Linux (T5 of `odd/tasks/desktop-windows-linux.md`,
S3: Flathub). **Nothing here has been built yet**: the manifest follows the
Flathub guidelines and the mpv 0.40 build files, and the `.desktop` and
metainfo files pass `desktop-file-validate` and `appstreamcli validate --no-net` (see below) except for the one warning `url-homepage-missing`, which waits for the public repository.

| File | What |
|------|------|
| `com.blackholecast.app.yml` | The manifest: runtime `org.gnome.Platform`, the permissions, libmpv (ffmpeg, libass, libplacebo, mpv) and the app |
| `com.blackholecast.app.desktop` | The desktop entry (`Exec=blackholecast`, id = app id) |
| `com.blackholecast.app.metainfo.xml` | The AppStream metadata Flathub shows |
| `com.blackholecast.app.png` | The icon, 512 px (the macOS app icon) |

## Permissions (`finish-args`)

| Argument | Why |
|----------|-----|
| `--share=network` | Feeds, episodes, the directory, the sync server |
| `--socket=wayland`, `--socket=fallback-x11` (+ `--share=ipc`) | Wayland first; X11 only without Wayland |
| `--socket=pulseaudio` | Audio (also covers PipeWire's pulse server) |
| `--device=dri` | The GPU for Flutter's renderer |
| `--talk-name=org.freedesktop.secrets` | Account tokens in the keyring (libsecret) |
| `--own-name=org.mpris.MediaPlayer2.blackholecast.*` | Media keys: `audio_service_mpris` owns `...blackholecast.instance<PID>` |

No filesystem access: the OPML import and export use the file chooser portal
(**to verify**: `file_picker` may call `zenity` or `kdialog`, which the
sandbox does not have; if so, use the portal or add the tool).

## Transcription engine

The `whisper_engine` plugin (on-device transcription, D34 and D35) is built
by `flutter build linux` like the other plugins, and links the FFmpeg module of
this manifest (libavformat, libavcodec, libswresample), which libmpv needs
anyway. Nothing else is needed in the manifest: no extra module, no extra
permission.

## libmpv and its licence

`media_kit_libs_linux` (MIT) links the **system** libmpv; it does not bundle
it, and the GNOME runtime does not ship it, so the manifest builds it.

- mpv is GPLv2+ by default and **LGPLv2.1+ with `-Dgpl=false`**. The manifest
  builds mpv that way and ffmpeg without `--enable-gpl` (OpenSSL needs
  `--enable-version3`, so ffmpeg is LGPLv3). Both are linked dynamically.
- The result is an LGPL libmpv next to the app in `/app/lib`. That does not
  force a licence on the app, but the licence decision (D4, still open) must
  keep the LGPL obligations: ship the libraries as separate `.so` files, keep
  the sources reachable (the manifest's pinned archives are that), and credit
  them in the About screen.
- Adding a codec that is GPL-only (x264, x265...) or a non-free one would
  change this; the manifest builds none and no video decoders either.
- The metainfo `project_license` is a **placeholder** (`LicenseRef-proprietary`)
  because D4 is open. Set the real SPDX id when D4 closes. This is not a
  licence file or header (AGENTS.md forbids those until then).

## Build and test locally

```sh
flatpak install flathub org.gnome.Platform//50 org.gnome.Sdk//50
cd packaging/flatpak
flatpak-builder --user --install --force-clean build-dir com.blackholecast.app.yml
flatpak run com.blackholecast.app
```

(Use the latest stable GNOME runtime; `50` is the one the manifest names.)
The `blackholecast` module builds with the network, so this only works
locally. Things to expect to adjust on the first build: the mpv and libplacebo
option names (checked against 0.40's `meson.options` only), the ffmpeg
component lists (a missing demuxer or decoder shows as an episode that does
not play: add it), and the `dir` source (it copies `app/` without `build/`).

Check the files without building:

```sh
desktop-file-validate com.blackholecast.app.desktop
appstreamcli validate --no-net com.blackholecast.app.metainfo.xml
```

## Before submitting to Flathub

1. Close D4 and set the licence in the metainfo.
2. Flathub builds **offline**. Generate the offline manifest with
   [`flatpak-flutter`](https://github.com/TheAppgineer/flatpak-flutter) (it
   pins the Flutter SDK and every pub and native-asset download, including the
   `sqlite3` prebuilt library the build hook fetches) and drop the
   `--share=network` build argument.
3. Source from a tagged release of the public repository, not `type: dir`.
4. Add the metainfo `url`, `screenshots` (16:9, public URLs) and a `releases`
   entry per version; the Flathub linter (`flatpak-builder-lint`) must pass.
5. The app id `com.blackholecast.app` needs the project's domain, or the
   `io.github.<user>.<repo>` form, as Flathub verifies ownership.
6. Test under GNOME on Wayland and X11, and on KDE.
