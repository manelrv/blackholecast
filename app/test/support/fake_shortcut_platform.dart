import 'package:blackholecast/domain/shortcuts.dart';

/// Shortcut platform double: records the lists it was given and lets a test
/// tap a shortcut. [launchAction] is what the OS reports at once on a cold
/// start from a shortcut (the real plugin does the same on `initialize`).
class FakeShortcutPlatform implements ShortcutPlatform {
  FakeShortcutPlatform({this.launchAction});

  final ShortcutAction? launchAction;
  void Function(ShortcutAction action)? _onAction;

  /// Every list set, oldest first.
  final lists = <List<ShortcutEntry>>[];

  List<ShortcutEntry> get current => lists.last;

  List<String> get titles => [for (final e in current) e.title];

  @override
  void listen(void Function(ShortcutAction action) onAction) {
    _onAction = onAction;
    final launch = launchAction;
    if (launch != null) onAction(launch);
  }

  @override
  Future<void> setShortcuts(List<ShortcutEntry> entries) async {
    lists.add(entries);
  }

  /// The user taps a shortcut of the icon while the app runs.
  void tap(ShortcutAction action) => _onAction!(action);
}

/// Siri / Shortcuts double: [launchAction] is what an App Intent that ran
/// before Dart was ready reports at once.
class FakeIntentsShortcutSource implements IntentsShortcutSource {
  FakeIntentsShortcutSource({this.launchAction});

  final ShortcutAction? launchAction;
  void Function(ShortcutAction action)? _onAction;

  @override
  void listen(void Function(ShortcutAction action) onAction) {
    _onAction = onAction;
    final launch = launchAction;
    if (launch != null) onAction(launch);
  }

  /// An intent runs while the app is open.
  void run(ShortcutAction action) => _onAction!(action);
}
