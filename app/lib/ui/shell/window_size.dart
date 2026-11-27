/// Material window size classes (S2 of `odd/tasks/adaptive-layout.md`), by the
/// width of the window in logical pixels.
library;

enum WindowSizeClass {
  /// Under 600: phones; the bottom bar.
  compact,

  /// 600 to 839: the navigation rail.
  medium,

  /// 840 to 1199: the sidebar (or the rail, when collapsed).
  expanded,

  /// 1200 and over: as expanded, with more room.
  large;

  /// The class of a window [width] wide (logical pixels). A window under
  /// [shortMax] high (a phone in landscape) gets at most [medium]: a sidebar
  /// needs height as well as width.
  static WindowSizeClass of(double width, {double? height}) {
    if (width < compactMax) return compact;
    if (width < mediumMax) return medium;
    if (height != null && height < shortMax) return medium;
    if (width < expandedMax) return expanded;
    return large;
  }

  static const double compactMax = 600;
  static const double mediumMax = 840;
  static const double expandedMax = 1200;
  static const double shortMax = 480;

  /// Whether a sidebar fits (expanded and large).
  bool get fitsSidebar => index >= expanded.index;

  /// Whether the Now Playing column fits (large only; a short window never
  /// is large).
  bool get showsNowPlaying => this == large;
}
