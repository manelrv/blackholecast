/// App shortcuts (D29): the four actions every entry point shares (the icon
/// long press on Android and iOS, Siri and the iOS Shortcuts app) and the one
/// dispatcher that runs them.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

/// What a shortcut does. The [id] is stable: it is the quick action type and
/// the name the iOS App Intents send over the method channel.
enum ShortcutAction {
  /// Resume the first Continue listening item and open the player.
  resume('resume'),

  /// Open the Up Next tab.
  upNext('up_next'),

  /// Open Home's full New episodes list.
  newEpisodes('new_episodes'),

  /// Open Search with the keyboard up.
  search('search'),

  // Desktop menu bar (T3c). Appended after the four above, whose ids the
  // quick actions and the iOS App Intents use.

  /// Show the Home tab at its root.
  home('home'),

  /// Show the Library tab at its root.
  library('library'),

  /// Show the You tab at its root.
  you('you'),

  /// Open Settings.
  settings('settings'),

  /// Start the OPML import (file picker, then the preview).
  importOpml('import_opml'),

  /// Export the subscriptions as an OPML file.
  exportOpml('export_opml'),

  // Widgets (iOS).

  /// Open the player over the shell, without changing what plays: a tap on a
  /// home-screen or lock-screen widget.
  player('player');

  const ShortcutAction(this.id);

  final String id;

  /// The action with [id], or null when it is not one of ours.
  static ShortcutAction? fromId(String? id) {
    for (final action in values) {
      if (action.id == id) return action;
    }
    return null;
  }
}

/// A shortcut as the launcher shows it.
class ShortcutEntry {
  const ShortcutEntry(this.action, this.title);

  final ShortcutAction action;
  final String title;

  @override
  bool operator ==(Object other) =>
      other is ShortcutEntry && other.action == action && other.title == title;

  @override
  int get hashCode => Object.hash(action, title);

  @override
  String toString() => '${action.id}: $title';
}

/// The platform side of the icon shortcuts.
abstract interface class ShortcutPlatform {
  /// Starts delivering taps to [onAction], including the one that launched
  /// the app.
  void listen(void Function(ShortcutAction action) onAction);

  /// Replaces the shortcuts of the app icon.
  Future<void> setShortcuts(List<ShortcutEntry> entries);
}

/// A platform without shortcuts (tests, desktop).
class NoShortcutPlatform implements ShortcutPlatform {
  const NoShortcutPlatform();

  @override
  void listen(void Function(ShortcutAction action) onAction) {}

  @override
  Future<void> setShortcuts(List<ShortcutEntry> entries) async {}
}

/// Siri and the iOS Shortcuts app: the App Intents send the id of the action
/// they ran.
abstract interface class IntentsShortcutSource {
  /// Starts delivering actions to [onAction], including the ones that ran
  /// before this call (a cold start from an intent).
  void listen(void Function(ShortcutAction action) onAction);
}

/// No intents (tests, Android, desktop).
class NoIntentsShortcutSource implements IntentsShortcutSource {
  const NoIntentsShortcutSource();

  @override
  void listen(void Function(ShortcutAction action) onAction) {}
}

/// The one entry point of every shortcut source: [dispatch].
///
/// Until the shell is built (a cold start from a shortcut) actions wait in a
/// queue; [attach] runs them, in order and once each. Afterwards [dispatch]
/// runs the action at once.
class ShortcutDispatcher {
  FutureOr<void> Function(ShortcutAction)? _handler;
  final _pending = <ShortcutAction>[];

  /// Actions waiting for the shell.
  List<ShortcutAction> get pending => List.unmodifiable(_pending);

  void dispatch(ShortcutAction action) {
    if (_handler == null) {
      _pending.add(action);
      return;
    }
    _run(_handler!, action);
  }

  /// The shell is ready: [handler] runs the actions from now on, and first
  /// the queued ones.
  void attach(FutureOr<void> Function(ShortcutAction) handler) {
    _handler = handler;
    final queued = _pending.toList();
    _pending.clear();
    for (final action in queued) {
      _run(handler, action);
    }
  }

  /// The shell is gone: actions queue again.
  void detach(FutureOr<void> Function(ShortcutAction) handler) {
    if (_handler == handler) _handler = null;
  }

  void _run(FutureOr<void> Function(ShortcutAction) handler, ShortcutAction a) {
    unawaited(
      Future<void>.sync(() => handler(a)).catchError((Object e) {
        debugPrint('Shortcut ${a.id} failed (${e.runtimeType}).');
      }),
    );
  }
}
