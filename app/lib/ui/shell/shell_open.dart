import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The destinations a screen can be opened on from outside the shell.
enum ShellOpenTab {
  home,
  library,
  search,
  you,

  /// The destination on screen, left as it is (the screen goes on top of
  /// what it already shows): keeps the user's place.
  current,
}

/// A request to show a destination of the shell at its root and, with a
/// [builder], put one screen on it (what the search actions do for History,
/// Library lists...).
class ShellOpenRequest {
  const ShellOpenRequest(this.tab, this.builder, {this.keepOverlays = false});

  final ShellOpenTab tab;

  /// The screen to put on [tab]; null only shows the tab.
  final WidgetBuilder? builder;

  /// Leave what is open over the shell (a dialog, the full player) as it is:
  /// the screen goes on the destination underneath. For something that
  /// arrives on its own (a file dropped on the window) and must not dismiss a
  /// question the user is answering.
  final bool keepOverlays;
}

/// The latest [ShellOpenRequest]; the shell listens and runs each one. Each
/// request is a new object, so asking for the same screen twice runs twice.
final shellOpenProvider =
    NotifierProvider<ShellOpenNotifier, ShellOpenRequest?>(
      ShellOpenNotifier.new,
    );

class ShellOpenNotifier extends Notifier<ShellOpenRequest?> {
  @override
  ShellOpenRequest? build() => null;

  void open(
    ShellOpenTab tab,
    WidgetBuilder builder, {
    bool keepOverlays = false,
  }) => state = ShellOpenRequest(tab, builder, keepOverlays: keepOverlays);

  /// Shows [tab] at its root with nothing on it, and no keyboard (Home's
  /// "keep discovering" opens Search to its shelves).
  void show(ShellOpenTab tab) => state = ShellOpenRequest(tab, null);
}
