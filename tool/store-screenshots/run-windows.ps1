# Takes the Microsoft Store desktop screenshots of one UI language (client area
# 1600x900, 16:9) and copies them to store/microsoft-store/screenshots/<listing
# locale>/.
#
#   powershell -ExecutionPolicy Bypass -File tool\store-screenshots\run-windows.ps1 -Lang <en|es|ca>
#
# Mirrors run-macos.sh. The app is built with its own version-info identity
# (CompanyName com.blackholecast.screenshots, ProductName "BlackholeCast
# Screenshots"), so path_provider resolves its data folders to
# %APPDATA%\com.blackholecast.screenshots\... and %LOCALAPPDATA%\... and the
# installed BlackholeCast and its data (com.blackholecast\BlackholeCast) are
# never touched. The identity comes from a temporary edit of
# app\windows\runner\Runner.rc that is put back at the end (the equivalent of
# XCODE_XCCONFIG_FILE on the Mac); the run checks the identity of the process
# it launches and stops otherwise. Both screenshot data folders are deleted at
# the end.
#
# The test is the same one as on the other platforms, run with
# `flutter drive --profile -d windows`. When it logs `SCREENSHOT <name>`, this
# script takes the client area of the app window alone (windows_window.ps1:
# the window put on top and its client area copied from the screen: no
# frame, no shadow) and fails unless every picture is
# <Width> x <Height> and there are 8.
#
# Needs Flutter and the Visual Studio C++ build tools (as for any Windows
# build), and the demo content served at http://localhost:<Port> (default
# 8765). It uses a server that already answers there (for example the Mac's
# `python3 tool/store-screenshots/demo/serve.py` through
# `ssh -R 8765:localhost:8765 <vm>`), or else starts demo\serve.py when Python
# is installed and demo\out holds the content generated for that base URL (see
# run.sh: generating it needs macOS `say`, ffmpeg and Playwright, so copy
# demo\out from the Mac).
#
# It must run in the interactive desktop session (not a plain SSH session,
# which has no desktop): for example as a scheduled task with /it as the
# logged-on user. Do not touch the app window until it ends (about 5 minutes).
param(
  [Parameter(Mandatory = $true)][ValidateSet('en', 'es', 'ca')][string]$Lang,
  [int]$Width = 1600,
  [int]$Height = 900,
  [int]$Port = 8765
)
$ErrorActionPreference = 'Stop'

$listing = @{ en = 'en-US'; es = 'es-ES'; ca = 'ca' }[$Lang]
$company = 'com.blackholecast.screenshots'
$product = 'BlackholeCast Screenshots'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$appDir = Join-Path $root 'app'
$demo = Join-Path $PSScriptRoot 'demo'
$base = "http://localhost:$Port"
$rc = Join-Path $appDir 'windows\runner\Runner.rc'
$out = Join-Path ([IO.Path]::GetTempPath()) ("bhc-shots-" + [guid]::NewGuid().ToString('N'))
$log = Join-Path $out 'drive.log'
$dest = Join-Path $root "store\microsoft-store\screenshots\$listing"
$dataDirs = @(
  (Join-Path $env:APPDATA $company),
  (Join-Path $env:LOCALAPPDATA $company)
)

. (Join-Path $PSScriptRoot 'windows_window.ps1')

function Stop-Tree([int]$ProcessId) {
  & taskkill.exe /T /F /PID $ProcessId 2>&1 | Out-Null
}

# The app allows one instance per session: with the installed app running, the
# screenshots build would only bring that window forward.
if (Get-Process -Name blackholecast -ErrorAction SilentlyContinue) {
  throw 'BlackholeCast is running; close it before the screenshot run.'
}
foreach ($d in $dataDirs) {
  if (Test-Path $d) { throw "$d exists from an earlier run; delete it first." }
}
$work = [BhcWin]::WorkArea()
if (($work.Right - $work.Left) -lt $Width -or ($work.Bottom - $work.Top) -lt $Height) {
  throw ("the work area of the primary display is {0}x{1}; the window needs {2}x{3} plus its frame. " -f
    ($work.Right - $work.Left), ($work.Bottom - $work.Top), $Width, $Height)
}
$flutter = (Get-Command flutter -ErrorAction Stop).Source

New-Item -ItemType Directory -Force $out | Out-Null
$server = $null
$drive = $null
$rcBackup = [IO.File]::ReadAllBytes($rc)
$status = 1
try {
  # --- Demo content ---------------------------------------------------------
  function Test-Demo {
    try {
      $feed = Invoke-WebRequest -UseBasicParsing "$base/feeds/frecuencias.xml" -TimeoutSec 5
      return $feed.Content.Contains("$base/")
    } catch { return $false }
  }
  if (-not (Test-Demo)) {
    $python = Get-Command python -ErrorAction SilentlyContinue
    $works = $python -and ((& python -c 'print(1)' 2>$null) -eq '1')
    if (-not $works -or -not (Test-Path (Join-Path $demo 'out\base.txt'))) {
      throw ("nothing serves the demo content at $base. Serve it there (the Mac's " +
        "serve.py through ssh -R $Port`:localhost:$Port), or install Python and copy " +
        "tool\store-screenshots\demo\out here, generated for $base.")
    }
    if ((Get-Content (Join-Path $demo 'out\base.txt') -Raw).Trim() -ne $base) {
      throw "demo\out was generated for another base URL; regenerate it for $base (see run.sh)."
    }
    $server = Start-Process -PassThru -WindowStyle Hidden python `
      -ArgumentList (Join-Path $demo 'serve.py'), $Port
    Start-Sleep -Seconds 2
    if (-not (Test-Demo)) { throw "the demo server did not answer at $base" }
  }

  # --- Own identity, then build --------------------------------------------
  $text = [Text.Encoding]::ASCII.GetString($rcBackup)
  $patched = $text.Replace('VALUE "CompanyName", "com.blackholecast" "\0"', "VALUE `"CompanyName`", `"$company`" `"\0`"").
    Replace('VALUE "ProductName", "BlackholeCast" "\0"', "VALUE `"ProductName`", `"$product`" `"\0`"")
  if ($patched -eq $text -or -not $patched.Contains($company) -or -not $patched.Contains($product)) {
    throw 'Runner.rc has no CompanyName/ProductName to replace; update run-windows.ps1.'
  }
  [IO.File]::WriteAllBytes($rc, [Text.Encoding]::ASCII.GetBytes($patched))

  Set-Location $appDir
  $defines = @("--dart-define=SCREENSHOT_LOCALE=$Lang", "--dart-define=SCREENSHOT_BASE=$base")
  $target = 'integration_test\store_screenshots_test.dart'
  $buildLog = Join-Path $out 'build.log'
  & cmd.exe /c "`"$flutter`" build windows --profile --target=$target $($defines -join ' ') > `"$buildLog`" 2>&1"
  if ($LASTEXITCODE -ne 0) { Get-Content $buildLog -Tail 40 | Write-Error; throw 'flutter build windows failed' }
  $exe = Get-ChildItem (Join-Path $appDir 'build\windows') -Recurse -Filter blackholecast.exe |
    Where-Object { $_.FullName -match '\\Profile\\' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $exe -or $exe.VersionInfo.ProductName -ne $product -or $exe.VersionInfo.CompanyName -ne $company) {
    throw "the built app has not the screenshots identity ($($exe.FullName)); not launching."
  }

  Write-Host 'Do not touch the app window until the run ends (about 5 minutes).'

  # --- Run the test, take the pictures -------------------------------------
  # flutter drive does not exit when the test fails: watch the log, stop at the
  # first failure and at 15 minutes at the latest.
  # (The extra outer quotes keep cmd from stripping the first and last one.)
  $drive = Start-Process -PassThru -WindowStyle Hidden cmd.exe -ArgumentList '/c',
    "`"`"$flutter`" drive --profile --driver=test_driver\integration_test.dart --target=$target -d windows $($defines -join ' ') > `"$log`" 2>&1`""
  $started = Get-Date
  $window = [IntPtr]::Zero
  $position = 0L
  $pending = ''
  while ($true) {
    if (((Get-Date) - $started).TotalSeconds -gt 900) {
      Stop-Tree $drive.Id
      throw "flutter drive took over 15 minutes; stopped (log: $log)"
    }
    # New log text.
    if (Test-Path $log) {
      $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
      try {
        [void]$fs.Seek($position, 'Begin')
        $chunk = (New-Object IO.StreamReader $fs).ReadToEnd()
        $position = $fs.Position
      } finally { $fs.Dispose() }
      $pending += $chunk
    }
    $parts = $pending -split "`r?`n"
    $pending = $parts[-1]
    $lines = @(if ($parts.Count -gt 1) { $parts[0..($parts.Count - 2)] })
    foreach ($line in $lines) {
      if ($line -match 'Test failed|\[E\]|Failure Details') {
        Stop-Tree $drive.Id
        Get-Content $log -Tail 50 | Write-Host
        throw "the screenshot test failed; full log: $log (kept)"
      }
    }
    # The app window: found once, checked for its identity, sized once.
    if ($window -eq [IntPtr]::Zero) {
      $app = Get-Process -Name blackholecast -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($app) {
        $info = $app.MainModule.FileVersionInfo
        if ($info.ProductName -ne $product) {
          Stop-Tree $drive.Id; Stop-Process -Id $app.Id -Force
          throw "the running app is `"$($info.ProductName)`", not the screenshots build; stopped."
        }
        $found = Find-BhcWindow $app.Id
        if ($found -ne [IntPtr]::Zero) {
          if (-not (Set-BhcClientSize $found $Width $Height)) {
            Stop-Tree $drive.Id
            throw "could not size the window to ${Width}x${Height} (got $(Get-BhcClientSize $found))"
          }
          $window = $found
        }
      }
    }
    foreach ($line in $lines) {
      if ($line -match 'SCREENSHOT (\S+)') {
        $name = $Matches[1]
        if ($window -eq [IntPtr]::Zero) { throw "SCREENSHOT $name before the app window was found" }
        $size = Get-BhcClientSize $window
        if ($size -ne "${Width}x${Height}") { throw "the window client area is $size at $name, want ${Width}x${Height}" }
        Save-BhcClient $window (Join-Path $out "$name.png")
        Write-Host "took $name"
      }
    }
    if ($drive.HasExited) {
      if ($drive.ExitCode -ne 0) {
        if (Test-Path $log) { Get-Content $log -Tail 50 | Write-Host }
        throw "flutter drive failed ($($drive.ExitCode)); log: $log (kept)"
      }
      break
    }
    Start-Sleep -Milliseconds 300
  }

  # --- Check and copy -------------------------------------------------------
  $pngs = Get-ChildItem $out -Filter *.png | Sort-Object Name
  if ($pngs.Count -ne 8) { throw "expected 8 screenshots, got $($pngs.Count)" }
  foreach ($f in $pngs) {
    $img = [System.Drawing.Image]::FromFile($f.FullName)
    try { $got = "$($img.Width)x$($img.Height)" } finally { $img.Dispose() }
    Write-Host "$($f.Name): $got"
    if ($got -ne "${Width}x${Height}") { throw "$($f.Name) is $got, want ${Width}x${Height}" }
  }
  New-Item -ItemType Directory -Force $dest | Out-Null
  Get-ChildItem $dest -Filter *.png | Remove-Item
  Copy-Item (Join-Path $out '*.png') $dest
  Write-Host "copied to $dest"
  $status = 0
} finally {
  [IO.File]::WriteAllBytes($rc, $rcBackup)
  if ($drive -and -not $drive.HasExited) { Stop-Tree $drive.Id }
  Get-Process -Name blackholecast -ErrorAction SilentlyContinue |
    Where-Object { $_.MainModule.FileVersionInfo.ProductName -eq $product } | Stop-Process -Force
  if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
  foreach ($d in $dataDirs) {
    if (Test-Path $d) { Remove-Item -Recurse -Force $d }
  }
  if ($status -eq 0) { Remove-Item -Recurse -Force $out }
}
exit $status
