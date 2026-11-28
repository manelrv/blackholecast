import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The destinations a screen can be opened on from outside the shell.
enum ShellOpenTab { home, library, you }

/// A request to show a destination of the shell at its root and put one
/// screen on it (what the search actions do for History, Library lists...).
class ShellOpenRequest {
  const ShellOpenRequest(this.tab, this.builder);

  final ShellOpenTab tab;
  final WidgetBuilder builder;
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

  void open(ShellOpenTab tab, WidgetBuilder builder) =>
      state = ShellOpenRequest(tab, builder);
}
