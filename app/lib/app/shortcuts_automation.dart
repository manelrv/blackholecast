import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/shortcuts.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/providers.dart';

/// The podcast name is cut to this many characters in the Resume shortcut
/// title: launchers show only about 25 characters of it.
const shortcutPodcastNameLimit = 18;

/// The shortcuts of the app icon, in the order of S2: Resume (only with
/// [resumePodcast], the podcast of the first Continue listening item; absent
/// when nothing is started), Up Next, New episodes and Search.
List<ShortcutEntry> shortcutEntries(
  AppLocalizations l10n, {
  String? resumePodcast,
}) => [
  if (resumePodcast != null)
    ShortcutEntry(
      ShortcutAction.resume,
      l10n.shortcutResume(_short(resumePodcast)),
    ),
  ShortcutEntry(ShortcutAction.upNext, l10n.shortcutUpNext),
  ShortcutEntry(ShortcutAction.newEpisodes, l10n.shortcutNewEpisodes),
  ShortcutEntry(ShortcutAction.search, l10n.shortcutSearch),
];

String _short(String name) {
  final text = name.trim();
  final runes = text.runes.toList();
  if (runes.length <= shortcutPodcastNameLimit) return text;
  return '${String.fromCharCodes(runes.take(shortcutPodcastNameLimit - 1)).trimRight()}…';
}

/// Connects the platform shortcuts (D29): taps go to the
/// [ShortcutDispatcher], and the shortcut list of the icon follows the
/// language and the first Continue listening item (set again only when it
/// changed, after a short pause).
class ShortcutsAutomation extends ConsumerStatefulWidget {
  const ShortcutsAutomation({
    super.key,
    required this.child,
    this.debounce = const Duration(milliseconds: 500),
  });

  final Widget child;
  final Duration debounce;

  @override
  ConsumerState<ShortcutsAutomation> createState() =>
      _ShortcutsAutomationState();
}

class _ShortcutsAutomationState extends ConsumerState<ShortcutsAutomation> {
  List<ShortcutEntry>? _applied;
  List<ShortcutEntry>? _wanted;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final dispatcher = ref.read(shortcutDispatcherProvider);
    ref.read(shortcutPlatformProvider).listen(dispatcher.dispatch);
    ref.read(intentsShortcutSourceProvider).listen(dispatcher.dispatch);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule(List<ShortcutEntry> entries) {
    if (_listEquals(entries, _wanted)) return;
    _wanted = entries;
    _timer?.cancel();
    if (_listEquals(entries, _applied)) return;
    _timer = Timer(widget.debounce, _apply);
  }

  void _apply() {
    final entries = _wanted;
    if (entries == null) return;
    _applied = entries;
    unawaited(
      ref
          .read(shortcutPlatformProvider)
          .setShortcuts(entries)
          .then<void>(
            (_) {},
            onError: (Object _) {
              // The launcher may refuse (shortcut limits); the next change retries.
              _applied = null;
            },
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final podcast = ref.watch(
      continueListeningProvider.select(
        (items) => items.isEmpty ? null : items.first.podcast.title,
      ),
    );
    _schedule(shortcutEntries(l10n, resumePodcast: podcast));
    return widget.child;
  }
}

bool _listEquals(List<ShortcutEntry>? a, List<ShortcutEntry>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
