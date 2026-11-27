import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:quick_actions/quick_actions.dart';

import '../../domain/shortcuts.dart';

/// [ShortcutPlatform] over the `quick_actions` plugin: launcher shortcuts on
/// Android, Home Screen quick actions on iOS. Other platforms ignore both.
///
/// Icons: on Android the plugin takes the name of a drawable
/// (`ic_shortcut_*`, `android/app/src/main/res/drawable`); on iOS it takes the
/// name of an image in the Runner asset catalog (`Shortcut*`, template
/// images). SF Symbols are not reachable through the plugin.
class QuickActionsShortcutPlatform implements ShortcutPlatform {
  QuickActionsShortcutPlatform({QuickActions? plugin})
    : _plugin = plugin ?? const QuickActions();

  final QuickActions _plugin;

  static const _androidIcons = {
    ShortcutAction.resume: 'ic_shortcut_resume',
    ShortcutAction.upNext: 'ic_shortcut_up_next',
    ShortcutAction.newEpisodes: 'ic_shortcut_new_episodes',
    ShortcutAction.search: 'ic_shortcut_search',
  };

  static const _iosIcons = {
    ShortcutAction.resume: 'ShortcutResume',
    ShortcutAction.upNext: 'ShortcutUpNext',
    ShortcutAction.newEpisodes: 'ShortcutNewEpisodes',
    ShortcutAction.search: 'ShortcutSearch',
  };

  @override
  void listen(void Function(ShortcutAction action) onAction) {
    if (!_supported) return;
    _plugin.initialize((type) {
      final action = ShortcutAction.fromId(type);
      if (action != null) onAction(action);
    });
  }

  @override
  Future<void> setShortcuts(List<ShortcutEntry> entries) {
    if (!_supported) return Future<void>.value();
    final ios = _isIos;
    return _plugin.setShortcutItems([
      for (final e in entries)
        ShortcutItem(
          type: e.action.id,
          localizedTitle: e.title,
          icon: (ios ? _iosIcons : _androidIcons)[e.action],
        ),
    ]);
  }

  bool get _supported =>
      defaultTargetPlatform == TargetPlatform.android || _isIos;

  bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;
}
