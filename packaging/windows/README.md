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
Add-AppxPackage app\build\windows\arm64\runner\Release\blackholecast.msix
```

Without "C++ Clang tools for Windows" (Visual Studio Installer > Modify >
Individual components > "C++ Clang tools for Windows", or the same option of the
Build Tools workload) the build stops while configuring `whisper_engine` with
a message that names the component; the ClangCL toolset has to exist for the
architecture being built (ARM64 or x64).

Run `Add-AppxPackage` in a desktop session, not over SSH: deployment fails
there with `0x80070005` (PLM). The app starts from the Start menu ("BlackholeCast",
app id `com.blackholecast.app_kav1hnfyx6hvc!blackholecast`).

`sideload-test.ps1` builds `flutter build windows --release` for the machine's
architecture (`-Architecture arm64` or `x64`), makes the self-signed certificate
`CN=BlackholeCast Test` in the user's certificate store if it is not there,
trusts its public part in `LocalMachine\TrustedPeople` (so the machine accepts
this package and nothing else signed by someone else) and runs
`dart run msix:create` with the settings of `msix_config` in `app/pubspec.yaml`,
signing from the store: no key file is written. Remove the trust when done:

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
