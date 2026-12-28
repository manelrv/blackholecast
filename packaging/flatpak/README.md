# Flatpak (Flathub)

Packaging of BlackholeCast for Linux (T5 of `odd/tasks/desktop-windows-linux.md`,
S3: Flathub; T18 and S18 of `odd/tasks/launch-fixes.md`: the offline build).
The build is **offline**: no build module has network access, every source is
pinned by hash (SHA-256, or SHA-512 where flatpak-flutter generates it) or by
git commit in the manifest or in `generated/`. The first full build ran in the
GitHub Actions job on 2026-12-24 (run 51566251866: every module built offline,
`flutter build linux --release --no-pub`, bundle uploaded). Running that bundle
on a Linux desktop (audio, keyring, media keys) is still to be checked.

For 1.0 this bundle is the Linux download on blackholecast.com; Flathub comes
after the launch (D56 amendment in `docs/product-spec.md`, 2026-12-28).
Flathub's [Generative AI policy](https://docs.flathub.org/docs/for-app-authors/requirements)
says "Flathub manifests must not contain AI-generated or AI-assisted content"
and forbids AI tools from opening the submission pull request or writing its
text, so the Flathub manifest and pull request are written by the maintainer by
hand, with the AI-assisted parts of the app disclosed. The files here are the
project's own build, not the Flathub submission.

| File | What |
|------|------|
| `flatpak-flutter.yml` | The input manifest, the one to edit: runtime `org.gnome.Platform`, the permissions, libmpv (ffmpeg, libass, libplacebo, mpv) and the app |
| `com.blackholecast.BlackholeCast.yml` | The offline manifest, **generated** from the input (do not edit) |
| `generated/` | Generated with it: the Flutter 3.50.4 SDK module, `sources/pubspec.json` (every pub package, the native downloads), `patches/flutter/shared.sh.patch` |
| `foreign.json` | Our override of the native download of `sqlite3` 3.9.1 (see below) |
| `generate.sh` | Regenerates the three above |
| `com.blackholecast.BlackholeCast.desktop` | The desktop entry (`Exec=blackholecast %U`, id = app id; `MimeType` for `.opml` files and the `blackholecast://` links the share page opens) |
| `com.blackholecast.BlackholeCast.metainfo.xml` | The AppStream metadata Flathub shows |
| `com.blackholecast.BlackholeCast.png` | The icon, 512 px (the macOS app icon) |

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
  force a licence on the app (MPL-2.0, D4), but the LGPL obligations stay: ship the libraries as separate `.so` files, keep
  the sources reachable (the manifest's pinned archives are that), and credit
  them in the About screen.
- Adding a codec that is GPL-only (x264, x265...) or a non-free one would
  change this; the manifest builds none and no video decoders either.
- The metainfo `project_license` is `MPL-2.0`, the app's licence (D4,
  `app/LICENSE`); it names our code only, not the bundled libraries.

## Offline build

[flatpak-flutter](https://github.com/TheAppgineer/flatpak-flutter) turns the
input manifest into one that builds without network: it replaces the Flutter
git source with an SDK module (the Dart SDK and engine archives pinned by
sha256), adds every pub package from `pubspec.lock`, and the downloads some
plugins make at build time. What it pins for this app:

- **Flutter 3.50.4.** The tool ships ready-made SDK modules only up to 3.44.1;
  for any other tag it generates the module itself from the Flutter checkout
  (`flutter_sdk_generator`), which is how `generated/modules/flutter-sdk-3.50.4.json`
  was made. Keep the tag in `generate.sh` equal to `flutter-version` in
  `.github/workflows/ci.yml`.
- **`media_kit_libs_linux`**: the mimalloc archive its CMake downloads (the
  tool's own entry).
- **`sqlite3` 3.9.1**: the build hook downloads a prebuilt `libsqlite3.so`. The
  hook reuses a file whose SHA-256 matches its own table, so `foreign.json`
  places the two release files (x86_64 and aarch64, hashes as in
  `sqlite3-3.9.1/lib/src/hook/asset_hashes.dart`) in the hook's cache folders
  `download-0a658527` and `download-4ea9dfc1`. The tool's built-in `sqlite3`
  entry targets older versions (a patch and `download-static`) and does not fit
  3.9.1, hence the override. After a `sqlite3` upgrade, update `foreign.json`
  (new release tag, file hashes and folder names).
- The Dart-side plugins (`audio_service_mpris`, `just_audio_media_kit`,
  `flutter_secure_storage_linux`) need nothing more; `whisper_engine` builds from
  its vendored whisper.cpp and links the manifest's ffmpeg.

### Regenerate the offline manifest

After any change to `app/pubspec.lock`, the Flutter version, the SDK or
`flatpak-flutter.yml`: commit `app/pubspec.yaml` and `app/pubspec.lock`, then

```sh
packaging/flatpak/generate.sh
```

It needs network, git and Python 3.9+, clones the tool at the commit pinned in
the script into a temporary folder (it names it; delete it afterwards), and
rewrites `com.blackholecast.BlackholeCast.yml` and `generated/`. Review the diff and commit
it. The tool reads git sources only, so the script points it at the committed
tree and puts the `dir` source back afterwards.

## Build and test locally

```sh
flatpak install flathub org.gnome.Platform//50 org.gnome.Sdk//50 org.freedesktop.Sdk.Extension.llvm20//25.08
cd packaging/flatpak
printf '{}' > dart_defines.json   # the build reads it (see "Dart defines"); never commit it
flatpak-builder --user --install --force-clean build-dir com.blackholecast.BlackholeCast.yml
flatpak run com.blackholecast.BlackholeCast
```

Add `--sandbox` to prove the build is offline (it also refuses sources outside
the manifest folder, so it needs the app next to the manifest). The app source
is a `dir` source of the current tree (`../../app`, S18); it copies the folder
as it is, so remove `build/` folders of the packages first. Flutter and the
whisper engine need a few GiB of memory to build. Things to expect to adjust on
the first build: the mpv and libplacebo option names (checked against 0.40's
`meson.options` only) and the ffmpeg component lists (a missing demuxer or
decoder shows as an episode that does not play: add it).

## CI

`.github/workflows/flatpak.yml` builds the offline manifest as a matrix, x86_64
on `ubuntu-latest` and aarch64 on `ubuntu-24.04-arm` (jobs `Build (x86_64)` and
`Build (aarch64)`), in Flathub's `flatpak-github-actions:gnome-50` image (pinned
by digest; the digest is a multi-arch index with amd64 and arm64) with
`flatpak/flatpak-github-actions/flatpak-builder` (pinned by commit).
It runs by hand (Actions > Flatpak > Run workflow), and on pushes and pull
requests that change `packaging/flatpak/**`, `app/linux/**`, `app/packages/**`
(the app's own plugins, such as whisper_engine's Linux build),
`app/pubspec.yaml`, `app/pubspec.lock` or the workflow. The jobs are privileged
(flatpak-builder's sandbox) and have no secrets; a bundle built from a pull
request is untrusted and is never promoted to a release. Each lints the manifest
with `flatpak-builder-lint` (errors fail the job), writes an empty
`dart_defines.json`, builds, uploads `blackholecast.flatpak` as an artifact, and
lints the repository (report only until the metainfo has screenshots and a
release entry). No secrets, `contents: read`.

### Dart defines

The app reads its production API URL and app token from `--dart-define`s, as on
the other platforms. The Flatpak build is offline, so the manifest passes them
as a file source: `flutter build linux --release --no-pub
--dart-define-from-file=../dart_defines.json`, with `dart_defines.json` a
`type: file` source next to the manifest. The file is never committed (it is
written by CI or by you): `{}` for checks and local builds, the production
defines for release bundles. It is a build source, not part of `/app`, so it is
not in the bundle; only the compiled app carries the values, as in the Windows,
Android and iOS builds. If you edit `flatpak-flutter.yml`, `generate.sh` keeps
the `file` source.

## Release bundles

`.github/workflows/flatpak-release.yml` (T12, S15 of `odd/tasks/v1-launch.md`)
makes the files the website links to. It runs when a tag `v*` is pushed, or by
hand (Actions > Flatpak release > Run workflow, with the tag of an existing
tag); never on a pull request.

1. Job `Tag` checks the name (`v1.0.0`, optionally with a `-rc.1` suffix) and
   gives the version without the `v`.
2. Job `Bundle (x86_64)` and `Bundle (aarch64)` check out the tag, lint the
   manifest, write the repository secret `DART_DEFINES_PROD_JSON` (the contents
   of `app/dart_defines.prod.json`; the job fails with a clear error when it is
   empty or missing; the value is never printed) to
   `packaging/flatpak/dart_defines.json`, build with flatpak-builder, and
   delete the file again (also on failure). The bundle is built with
   `--runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo`
   (`repository-url` of the action), so installing it fetches GNOME 50 from
   Flathub by itself. Output: `blackholecast-<version>-x86_64.flatpak` and
   `blackholecast-<version>-aarch64.flatpak`, uploaded as run artifacts for 7
   days (no step cache: it would keep the sources).
3. Job `GitHub Release` (the only one with `contents: write`, no secret) writes
   `SHA256SUMS` and attaches both bundles to the GitHub Release of the tag,
   creating it as a **draft** when it does not exist. Publish it from the
   Releases page after checking the bundles. No signing secrets: the bundles
   are not GPG-signed (Flathub signs what it serves).

Setup, once: the repository secret `DART_DEFINES_PROD_JSON`
(Settings > Secrets and variables > Actions). Not checked by the author: the
real builds run only in CI after the push.

### Installing a release bundle (users)

```sh
flatpak install --user blackholecast-1.0.0-x86_64.flatpak   # or -aarch64
flatpak run com.blackholecast.BlackholeCast
```

The bundle names Flathub as its runtime repository, so `flatpak install`
fetches `org.gnome.Platform//50` from it, and offers to add the Flathub remote
when it is missing (or add it first: `flatpak remote-add --if-not-exists --user
flathub https://dl.flathub.org/repo/flathub.flatpakrepo`). Check the download with `sha256sum -c SHA256SUMS --ignore-missing`.

**Updates are by hand** until Flathub: download the new bundle and run the same
`flatpak install --user` command (replacing an installed bundle by a newer one is
to be confirmed on a desktop; `flatpak uninstall --user --keep-data` first is the fallback). When the app moves to
Flathub it keeps the same id, `com.blackholecast.BlackholeCast`, so the data in
`~/.var/app/com.blackholecast.BlackholeCast` stays and nothing is lost; remove
the bundle install (`flatpak uninstall --user --keep-data
com.blackholecast.BlackholeCast`, or just install from Flathub over it) when
switching.

Check the files without building:

```sh
desktop-file-validate com.blackholecast.BlackholeCast.desktop
appstreamcli validate --no-net com.blackholecast.BlackholeCast.metainfo.xml
```

## Before submitting to Flathub

1. Licence in the metainfo: done (`MPL-2.0`, D4).
2. Offline manifest: done (above); the CI run is its first real build, so a
   green run is the check.
3. Source from a tagged release of the public repository, not `type: dir`: in
   `flatpak-flutter.yml` replace the `dir` source by `type: git` (url, `tag`,
   `commit`; the metadata files then come from `packaging/flatpak` of the same
   tag, with `../packaging/flatpak/...` paths in the install commands) and run
   `generate.sh` again.
4. Add the metainfo `screenshots` (16:9, public URLs) and a `releases`
   entry per version; `flatpak-builder-lint` must pass on the repository too.
5. The app id is `com.blackholecast.BlackholeCast` on Linux (Flathub refuses ids
   ending in `.app`, so it differs from the store id `com.blackholecast.app`;
   T11 of `odd/tasks/v1-launch.md`); Flathub verifies the `blackholecast.com`
   domain after acceptance.
6. Test under GNOME on Wayland and X11, and on KDE.
7. The manifest uses GNOME 50; the linter already suggests GNOME 51: update the
   runtime and the SDK extension branch when submitting.
8. Write the Flathub manifest and the pull request by hand, disclosing the
   AI-assisted parts (see above).
