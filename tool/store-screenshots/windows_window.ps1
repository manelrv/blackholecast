# Helper for run-windows.ps1 (dot-sourced; Windows PowerShell 5.1).
#
#   Find-BhcWindow <pid>                 the main window handle of process <pid>
#   Set-BhcClientSize <hwnd> <w> <h>     restores the window, resizes it so its
#                                        client area is <w> x <h> pixels and
#                                        centres it on the primary work area
#   Get-BhcClientSize <hwnd>             "<w>x<h>" of the client area
#   Save-BhcClient <hwnd> <png path>     saves the client area of the window
#                                        alone (no frame, no shadow): the
#                                        screen is copied with the window put
#                                        on top (PrintWindow returns the stale
#                                        surface of a Flutter window)
#
# The process is made per-monitor DPI aware first, so every size is in
# physical pixels. Needs no administrator rights; it must run in the
# interactive (console) session, which is the one that has a desktop.
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class BhcWin {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  delegate bool EnumProc(IntPtr hwnd, IntPtr lparam);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
  [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint action, uint param, out RECT r, uint flags);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);

  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
  [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
  [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
  [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int sx, int sy, uint rop);
  [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
  [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);

  // The screen rectangle copied into a device-dependent bitmap (SRCCOPY |
  // CAPTUREBLT). Copying into a DIB (Graphics.CopyFromScreen) turns some exact
  // pixel values of this VM's display into black with alpha 0.
  public static IntPtr Capture(int x, int y, int w, int h) {
    IntPtr screen = GetDC(IntPtr.Zero);
    IntPtr dc = CreateCompatibleDC(screen);
    IntPtr bmp = CreateCompatibleBitmap(screen, w, h);
    IntPtr old = SelectObject(dc, bmp);
    bool ok = BitBlt(dc, 0, 0, w, h, screen, x, y, 0x40CC0020);
    SelectObject(dc, old); DeleteDC(dc); ReleaseDC(IntPtr.Zero, screen);
    if (!ok) { DeleteObject(bmp); return IntPtr.Zero; }
    return bmp;
  }

  // Takes the foreground for the window. A task started by the scheduler may
  // not (SetForegroundWindow is refused), and then a Start/Search flyout that
  // was open stays drawn over the window; an Alt key press first lets the
  // call through, and the flyout closes when the window is active.
  public static void Focus(IntPtr h) {
    keybd_event(0x12, 0, 0, UIntPtr.Zero);
    keybd_event(0x12, 0, 2, UIntPtr.Zero);
    SetForegroundWindow(h);
  }

  public static void DpiAware() { SetProcessDpiAwarenessContext(new IntPtr(-4)); }

  public static RECT WorkArea() {
    RECT r; SystemParametersInfo(0x0030, 0, out r, 0); return r;
  }

  // The visible top-level window of the Flutter runner class owned by pid.
  public static IntPtr Find(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows(delegate(IntPtr h, IntPtr l) {
      uint p; GetWindowThreadProcessId(h, out p);
      if (p != pid || !IsWindowVisible(h)) return true;
      StringBuilder c = new StringBuilder(256); GetClassName(h, c, 256);
      if (c.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW") { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
'@
[BhcWin]::DpiAware()

function Find-BhcWindow([int]$ProcessId) { [BhcWin]::Find([uint32]$ProcessId) }

function Get-BhcClientSize([IntPtr]$Window) {
  $c = New-Object BhcWin+RECT
  [void][BhcWin]::GetClientRect($Window, [ref]$c)
  '{0}x{1}' -f ($c.Right - $c.Left), ($c.Bottom - $c.Top)
}

function Set-BhcClientSize([IntPtr]$Window, [int]$Width, [int]$Height) {
  if ([BhcWin]::IsIconic($Window) -or [BhcWin]::IsZoomed($Window)) {
    [void][BhcWin]::ShowWindow($Window, 9)   # SW_RESTORE
  }
  $work = [BhcWin]::WorkArea()
  for ($i = 0; $i -lt 4; $i++) {
    $w = New-Object BhcWin+RECT; $c = New-Object BhcWin+RECT
    [void][BhcWin]::GetWindowRect($Window, [ref]$w)
    [void][BhcWin]::GetClientRect($Window, [ref]$c)
    $extraW = ($w.Right - $w.Left) - ($c.Right - $c.Left)
    $extraH = ($w.Bottom - $w.Top) - ($c.Bottom - $c.Top)
    $outerW = $Width + $extraW
    $outerH = $Height + $extraH
    $x = $work.Left + [int][Math]::Floor((($work.Right - $work.Left) - $outerW) / 2)
    $y = $work.Top + [int][Math]::Floor((($work.Bottom - $work.Top) - $outerH) / 2)
    # SWP_NOZORDER | SWP_NOACTIVATE
    [void][BhcWin]::SetWindowPos($Window, [IntPtr]::Zero, $x, $y, $outerW, $outerH, 0x0014)
    Start-Sleep -Milliseconds 400
    if ((Get-BhcClientSize $Window) -eq "${Width}x${Height}") { return $true }
  }
  return $false
}

# True when the bitmap is one flat colour (a failed capture is black or white).
function Test-BhcBlank([System.Drawing.Bitmap]$Bitmap) {
  $first = $Bitmap.GetPixel(0, 0).ToArgb()
  for ($y = 0; $y -lt $Bitmap.Height; $y += 37) {
    for ($x = 0; $x -lt $Bitmap.Width; $x += 41) {
      if ($Bitmap.GetPixel($x, $y).ToArgb() -ne $first) { return $false }
    }
  }
  return $true
}

function Save-BhcClient([IntPtr]$Window, [string]$Path) {
  $c = New-Object BhcWin+RECT
  [void][BhcWin]::GetClientRect($Window, [ref]$c)
  $origin = New-Object BhcWin+POINT
  [void][BhcWin]::ClientToScreen($Window, [ref]$origin)
  $cw = $c.Right - $c.Left; $ch = $c.Bottom - $c.Top
  # The window goes on top for the copy, so nothing else is in front of it.
  [void][BhcWin]::SetWindowPos($Window, [IntPtr](-1), 0, 0, 0, 0, 0x0003)  # TOPMOST, NOSIZE|NOMOVE
  [BhcWin]::Focus($Window)
  Start-Sleep -Milliseconds 700
  $hbitmap = [BhcWin]::Capture($origin.X, $origin.Y, $cw, $ch)
  if ($hbitmap -eq [IntPtr]::Zero) { throw "the capture of the window failed" }
  try { $shot = [System.Drawing.Image]::FromHbitmap($hbitmap) } finally { [void][BhcWin]::DeleteObject($hbitmap) }
  try {
    if (Test-BhcBlank $shot) { throw "the capture of the window is blank" }
    $rect = New-Object System.Drawing.Rectangle 0, 0, $cw, $ch
    $opaque = $shot.Clone($rect, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    try { $opaque.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $opaque.Dispose() }
  } finally {
    $shot.Dispose()
    [void][BhcWin]::SetWindowPos($Window, [IntPtr](-2), 0, 0, 0, 0, 0x0003)  # NOTOPMOST
  }
}
