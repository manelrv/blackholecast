<#
.SYNOPSIS
  Builds BlackholeCast for Windows and packs it into a test MSIX signed with a
  throwaway self-signed certificate, to sideload it on the build machine.

.DESCRIPTION
  Not for distribution: the certificate is made here and stays in this user's
  certificate store (the signature uses it from there, nothing is exported);
  only its public part is trusted on this machine (LocalMachine\TrustedPeople,
  so the script needs an elevated shell). The Microsoft Store signs its own
  package; a direct download needs a real certificate
  (docs/research/desktop-windows-linux.md). Remove the trust afterwards with
  Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Subject -eq 'CN=BlackholeCast Test' | Remove-Item

  Run from anywhere, in an elevated PowerShell with Flutter on the PATH:
    packaging\windows\sideload-test.ps1
    Add-AppxPackage -ForceUpdateFromAnyVersion app\build\windows\arm64\runner\Release\blackholecast.msix

  Install over the installed package, never after Remove-AppxPackage: removing
  it deletes the app's data (the library, downloads, transcripts). Windows
  refuses a package with the same version as the installed one but different
  content (0x80073CFB), even with -ForceUpdateFromAnyVersion, so every build
  gets its own version: 0.1.<S div 65536>.<S mod 65536>, with S the seconds
  since 2026-01-01 UTC (each field fits 0-65535 until 2162; two builds a
  second apart never collide). -Version overrides it. -ForceUpdateFromAnyVersion then also allows
  installing an older build over a newer one.

  Needs app\dart_defines.dev.json (the API URL and app token; not committed).
#>
param(
  # The architecture of the machine: arm64 or x64. The package is built for it.
  [ValidateSet('arm64', 'x64')]
  [string]$Architecture = $(if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }),
  [string]$Defines = 'dart_defines.dev.json',
  # The package version (four numbers, each up to 65535). By default it grows
  # with the clock, so a new build always updates the installed one.
  [string]$Version = $(
    $seconds = [long]([datetime]::UtcNow - [datetime]::new(2026, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalSeconds
    '0.1.{0}.{1}' -f [math]::Floor($seconds / 65536), ($seconds % 65536)
  )
)
$ErrorActionPreference = 'Stop'
$subject = 'CN=BlackholeCast Test'
# The test package keeps its own identity (not the Store one in msix_config), so
# it never replaces the Store package and installs over earlier test builds.
$identity = 'com.blackholecast.app'
$app = Join-Path $PSScriptRoot '..\..\app' | Resolve-Path
$work = Join-Path $app 'build\windows\msix-test'
New-Item -ItemType Directory -Force $work | Out-Null

$cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq $subject -and $_.NotAfter -gt (Get-Date) } | Select-Object -First 1
if (-not $cert) {
  $cert = New-SelfSignedCertificate -Type Custom -Subject $subject -KeyUsage DigitalSignature `
    -FriendlyName 'BlackholeCast test' -CertStoreLocation Cert:\CurrentUser\My `
    -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
}
$public = Join-Path $work 'trust.cer'
Export-Certificate -Cert $cert -FilePath $public | Out-Null
Import-Certificate -FilePath $public -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null

Push-Location $app
try {
  flutter build windows --release "--dart-define-from-file=$Defines"
  if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed' }
  # msix 3.18.0 resolves the arm64 build folder twice and exits unless
  # build\windows\arm64\arm64 exists (see windows-msix.yml).
  if ($Architecture -eq 'arm64') { New-Item -ItemType Directory -Force 'build\windows\arm64\arm64' | Out-Null }
  dart run msix:create --architecture $Architecture --identity-name $identity --publisher $subject --version $Version `
    --signtool-options "/v /fd SHA256 /sha1 $($cert.Thumbprint)"
  if ($LASTEXITCODE -ne 0) { throw 'msix:create failed' }
} finally {
  Pop-Location
}
Write-Host "Version $Version"
Write-Host "Install (keeps the data): Add-AppxPackage -ForceUpdateFromAnyVersion $app\build\windows\$Architecture\runner\Release\blackholecast.msix"
