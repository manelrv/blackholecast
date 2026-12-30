# Windows packaging (MSIX)

Two kinds of package come from the same `msix_config` in `app/pubspec.yaml`:

- **Store packages** (x64 and ARM64), built in GitHub Actions and uploaded by
  the maintainer to Partner Center. Unsigned: the Microsoft Store signs them.
- **A test package** to sideload on a Windows 11 machine, signed with a
  throwaway certificate (below).

There is no web installer and no code-signing certificate for now (maintainer
decision 2026-12-24): the Windows download is the Microsoft Store page,
https://apps.microsoft.com/detail/9PFR29CHGPFJ. The app is MPL-2.0 (D4,
decided).

## Store packages

Identity (public values from Partner Center): name `BlackholeCast.BlackholeCast`,
publisher `CN=A86EEC17-97B6-4722-AD19-00F8B4ECC105`, publisher display name
`BlackholeCast`, Store ID `9PFR29CHGPFJ`. They live in `msix_config`.

Maintainer steps:

1. Once: in the GitHub repository, Settings > Secrets and variables > Actions,
   add the secret `DART_DEFINES_PROD_JSON` with the whole contents of
   `app/dart_defines.prod.json` (the production API URL and app token; the file
   is git-excluded). The workflow fails with a clear message if it is empty.
2. Set the version in `app/pubspec.yaml` (see the version rule below),
   merge it, then Actions > "Windows MSIX (Store)" > Run workflow on `main`.
3. When both jobs are green, download the two artifacts
   `blackholecast-<package version>-x64.msix` and
   `blackholecast-<package version>-arm64.msix` (for example
   `blackholecast-1.0.23.0-x64.msix`).
4. In Partner Center, open the reserved app BlackholeCast, start a submission,
   upload both `.msix` files in Packages, complete the listing and submit. The
   Store signs the packages.

The workflow (`.github/workflows/windows-msix.yml`) runs by hand only, never on
pull requests, because it uses the secret. Per architecture (`windows-latest`
and `windows-11-arm`) it installs Flutter like the `windows-build` job of
`ci.yml`, writes the secret to `app/dart_defines.prod.json` (never printed),
runs `flutter build windows --release --dart-define-from-file=dart_defines.prod.json`
and `dart run msix:create --store --build-windows false --architecture <arch>
--version <version> --output-path build/msix`, deletes the defines file (also
when a step fails) and uploads the package for 14 days. `store: true` is not in
`msix_config`: msix 3.18.0 cannot switch it off from the command line, and it
skips signing, which the sideload test needs.

**Version rule.** The Store needs revision 0 and a higher version on every
submission, and the app keeps showing its version name. The workflow takes the
package version `<major>.<minor>.<build>.0` from `version:` in `app/pubspec.yaml`:
the build number (the part after `+`) is the third number (`1.0.0+23` gives
`1.0.23.0`; the patch is not used, and the app still shows `1.0.0`). It rises
with every build, so a new build never needs a new version name. Each part is
0-65535; the job fails with a clear message when the build number is missing or
out of range. Partner Center rejects an upload whose version is not higher than
the last published one, so keep raising the build number (never reuse one). The
artifact files carry the package version, so two builds of one version name are
told apart.

**Sideload and Store are different apps.** The test package keeps the identity
`com.blackholecast.app` (the script passes it), the Store package is
`BlackholeCast.BlackholeCast`: a different package family. The data of a
sideloaded install (database, downloads, transcripts) does not carry over to
the Store app, and both can be installed at once.

## Build and install a test package

In an **elevated** PowerShell on the Windows machine, with Flutter on the PATH,
Visual Studio 2022 Build Tools (C++ desktop workload, Windows 11 SDK, the ATL
component for the target architecture and, since W2, "C++ Clang tools for
Windows": `whisper_engine.dll` is built with clang-cl, see `docs/architecture.md`) and `app\dart_defines.dev.json` present
(not committed):

```powershell
packaging\windows\sideload-test.ps1
Add-AppxPackage -ForceUpdateFromAnyVersion app\build\windows\arm64\runner\Release\blackholecast.msix
```

Install new builds **over** the installed package: do not run
`Remove-AppxPackage` first, because uninstalling deletes the app's data (the
database, downloads and transcripts). Windows refuses a package whose version
equals the installed one when its content differs (`0x80073CFB`, even with
`-ForceUpdateFromAnyVersion`), so the script gives every build its own version,
`0.1.<S div 65536>.<S mod 65536>`, with S the seconds since 2026-01-01 UTC (each
field fits 0-65535 until 2162, so builds a second apart never collide;
`-Version` overrides it;
`msix_version` in `pubspec.yaml` is not used by the test builds; neither are
its Store identity name and publisher: the script passes its own).
`-ForceUpdateFromAnyVersion` also lets an older build replace a newer one, but
an older build cannot open a database a newer one already upgraded: it shows
the startup error. Keep a copy of the database before going back. The
update closes the running app: close it first.

Run `Add-AppxPackage` in a desktop session, not over SSH: deployment fails
there with `0x80070005` (PLM). The app starts from the Start menu ("BlackholeCast",
app id `com.blackholecast.app_kav1hnfyx6hvc!blackholecast`).

`sideload-test.ps1` builds `flutter build windows --release` for the machine's
architecture (`-Architecture arm64` or `x64`), makes the self-signed certificate
`CN=BlackholeCast Test` in the user's certificate store if it is not there,
trusts its public part in `LocalMachine\TrustedPeople` (so the machine accepts
this package and nothing else signed by someone else) and runs
`dart run msix:create` with the settings of `msix_config` (identity and publisher overridden) in `app/pubspec.yaml`,
signing from the store: no key file is written. Remove the trust and the
package when you no longer need them (this deletes the app's data):

```powershell
Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Subject -eq 'CN=BlackholeCast Test' | Remove-Item
Get-AppxPackage com.blackholecast.app | Remove-AppxPackage
```

## Files

- `logo.png`: the 512 px app icon (the macOS artwork) the package takes its
  tile logos from.
- `sideload-test.ps1`: the build and sign script above.

## File type and link

`msix_config` registers two extensions in the manifest (S7 of
`odd/tasks/v1-launch.md`): the `.opml` file type (`file_extension`, so
double-clicking or "Open with" an OPML file starts the app with its path) and
the `blackholecast` URL scheme (`protocol_activation`, the link the share
page's Open button uses). Neither needs a capability. Windows starts
`blackholecast.exe` with the path or URL as the argument, and a second launch
hands it to the running window (`app/windows/runner/main.cpp`).
The sideload test package has the same registrations under its own identity.
What Windows offers when both packages are installed is not set by the
manifest and has not been checked.

## Capabilities

`internetClient` is the only one declared; `msix` adds `runFullTrust`, which a
desktop (Win32) package needs. Background audio needs no capability in a
desktop package.

The package carries `whisper_engine.dll` (on-device transcription) next to
`blackholecast.exe`; it needs no extra capability or dependency beyond the Visual
C++ runtime the package already declares, and the decoder is Media Foundation
from the system.
