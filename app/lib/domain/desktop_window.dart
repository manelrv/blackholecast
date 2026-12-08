import 'package:flutter/foundation.dart' show ValueListenable;

/// The desktop window the player-only mode drives (S6, T3b).
///
/// The native side shrinks the window to a small player and restores the
/// previous frame, and can keep the window above others. Only platforms with
/// `PlatformServices.desktopWindow` have one; elsewhere the provider holds no
/// window and nothing is called.
///
/// On Linux the window has no native title bar (S4 of
/// `odd/tasks/desktop-windows-linux.md`): the header bar draws the window
/// buttons, which call [minimize], [toggleMaximize] and [close].
abstract interface class DesktopWindow {
  /// Shrinks the window to the player-only size (`true`) or restores the frame
  /// it had before (`false`).
  Future<void> setPlayerOnly(bool on);

  /// Puts the window above the other windows (`true`) or back to normal.
  Future<void> setAlwaysOnTop(bool on);

  /// Whether the window can be put above the others here. False where the
  /// compositor does not let an app do it (Wayland): the UI shows the control
  /// disabled, with the reason.
  Future<bool> keepOnTopSupported();

  /// Opens the compositor's window menu at the pointer (Linux: GNOME's has
  /// "Always on top"), for where [keepOnTopSupported] is false. True when the
  /// menu opened; false when it did not (or there is no such menu).
  Future<bool> showWindowMenu();

  /// Starts moving the window with the mouse (the unified title bar's empty
  /// area, T3d); the native side takes over until the button is released.
  Future<void> startDrag();

  /// The title bar's double-click: on macOS it zooms (the system default; the
  /// user's setting is not read, D40). On Linux it maximizes or restores the
  /// window.
  Future<void> zoom();

  /// Minimizes the window (the Linux header bar's button).
  Future<void> minimize();

  /// Maximizes the window, or restores it when it is maximized.
  Future<void> toggleMaximize();

  /// Enters or leaves full screen.
  Future<void> toggleFullScreen();

  /// Closes the window, which quits the app.
  Future<void> close();

  /// Whether the window is maximized; the native side reports each change.
  ValueListenable<bool> get maximized;
}
