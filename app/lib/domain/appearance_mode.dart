/// The appearance setting (S9): follow the system, or force dark or light.
/// A device preference, kept locally and never synced.
library;

enum AppearanceMode {
  system,
  dark,
  light;

  /// The stored [name]; null or an unknown value reads as [system].
  static AppearanceMode parse(String? value) {
    for (final mode in values) {
      if (mode.name == value) return mode;
    }
    return system;
  }
}

/// Where the appearance mode is kept.
abstract interface class AppearanceRepository {
  /// The mode; emits on listen and after every change.
  Stream<AppearanceMode> watch();

  /// Stores [mode].
  Future<void> set(AppearanceMode mode);
}

/// The id of the theme used until another is chosen (the bundled standard).
const String defaultThemeId = 'standard';

/// Where the chosen theme id is kept (S6): on this device only, like the
/// appearance mode. An id no bundled theme has reads as the standard theme.
abstract interface class ThemeChoiceRepository {
  /// The chosen id; emits on listen and after every change.
  Stream<String> watch();

  /// Stores the theme [id].
  Future<void> set(String id);
}
