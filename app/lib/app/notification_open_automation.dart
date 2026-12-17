import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/browse_tree.dart';
import '../domain/shortcuts.dart';
import '../state/providers.dart';
import '../ui/episode/episode_detail_screen.dart';
import '../ui/shell/shell_open.dart';

/// Opens what a new-episode notification is about when the user taps it (the
/// app running, in the background, or launched by the tap): the detail of the
/// episode when the notification named exactly one, else Home's new episodes
/// (also when the episode is gone or the target is not ours). Sits under the
/// navigator, and acts after a frame so the shell exists on a cold start.
class NotificationOpenAutomation extends ConsumerStatefulWidget {
  const NotificationOpenAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<NotificationOpenAutomation> createState() =>
      _NotificationOpenAutomationState();
}

class _NotificationOpenAutomationState
    extends ConsumerState<NotificationOpenAutomation> {
  @override
  void initState() {
    super.initState();
    unawaited(
      ref.read(newEpisodeNotifierProvider).listenForTaps(_onTap).catchError((
        Object e,
      ) {
        debugPrint(
          'Listening for notification taps failed (${e.runtimeType}).',
        );
      }),
    );
  }

  void _onTap(String? payload) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open(payload));
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  Future<void> _open(String? payload) async {
    final target = payload == null ? null : parseBrowseId(payload);
    if (target is BrowseEpisodeRef) {
      final podcasts = await ref.read(subscriptionsProvider.future);
      if (!mounted) return;
      for (final podcast in podcasts) {
        if (browseFeedKey(podcast.feedUrl) != target.feedKey) continue;
        for (final episode in podcast.episodes) {
          if (browseGuidKey(target.feedKey, episode.guid) == target.guidKey) {
            ref
                .read(shellOpenProvider.notifier)
                .open(
                  ShellOpenTab.home,
                  (_) =>
                      EpisodeDetailScreen(podcast: podcast, episode: episode),
                );
            return;
          }
        }
      }
    }
    ref.read(shortcutDispatcherProvider).dispatch(ShortcutAction.newEpisodes);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
