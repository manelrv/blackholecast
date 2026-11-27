/// The desktop window the player-only mode drives (S6, T3b).
///
/// The native side shrinks the window to a small player and restores the
/// previous frame, and can keep the window above others. Only platforms with
/// `PlatformServices.desktopWindow` have one; elsewhere the provider holds no
/// window and nothing is called.
abstract interface class DesktopWindow {
  /// Shrinks the window to the player-only size (`true`) or restores the frame
  /// it had before (`false`).
  Future<void> setPlayerOnly(bool on);

  /// Puts the window above the other windows (`true`) or back to normal.
  Future<void> setAlwaysOnTop(bool on);
}
