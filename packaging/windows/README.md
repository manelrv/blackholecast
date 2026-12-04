# Windows packaging (MSIX)

Slice W1 of `odd/tasks/desktop-windows-linux.md` (S10) only builds a test
package to sideload on a Windows 11 machine. There is no store submission, no
signing certificate and no licence text: D4 (licensing and monetization) is
still open (`AGENTS.md`).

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
`msix_version` in `pubspec.yaml` is not used by the test builds).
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
`dart run msix:create` with the settings of `msix_config` in `app/pubspec.yaml`,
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

## For the Store later

The Microsoft Store signs the package itself, so a Store build needs no
certificate: `msix_config` then needs the identity name, the publisher
(`CN=...`) and the publisher display name Partner Center assigns (today
`com.blackholecast.app`, `BlackholeCast` are placeholders), and the Store
upload flag of the `msix` package. Direct downloads outside the Store need a
real code-signing certificate
(`docs/research/desktop-windows-linux.md`, 4.1).

The package carries `whisper_engine.dll` (on-device transcription) next to
`blackholecast.exe`; it needs no extra capability or dependency beyond the Visual
C++ runtime the package already declares, and the decoder is Media Foundation
from the system.
