import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/announcements.dart';
import '../state/feed_refresh_controller.dart';
import '../state/providers.dart';

/// How often an open app on [platform] asks for a refresh, null for never.
///
/// Linux and Windows have no background task (`workmanager` is mobile only) and a
/// desktop window stays open for days, so the app checks every minute and
/// the controller's staleness rule ([FeedRefreshController.staleAfter]) decides
/// whether to refresh. A tick as long as that rule would land just under it
/// (the timer starts before the first refresh) and wait for the next one.
/// Elsewhere refreshes happen on start and resume only, as before.
Duration? periodicRefreshFor(TargetPlatform platform) =>
    platform == TargetPlatform.linux || platform == TargetPlatform.windows
    ? const Duration(minutes: 1)
    : null;

/// Refreshes every feed after the first frame and whenever the app comes back
/// to the foreground, unless the last refresh is less than 15 minutes old
/// (S6). With [every] it also asks again on that period while open (the same
/// staleness rule applies).
class RefreshOnResume extends ConsumerStatefulWidget {
  const RefreshOnResume({super.key, required this.child, this.every});

  final Widget child;

  /// The period of the extra checks; null for none.
  final Duration? every;

  @override
  ConsumerState<RefreshOnResume> createState() => _RefreshOnResumeState();
}

class _RefreshOnResumeState extends ConsumerState<RefreshOnResume> {
  late final AppLifecycleListener _listener;
  Timer? _timer;

  /// Gates still waiting (see [_storedRead]); released on dispose.
  final _gates = <void Function()>{};

  @override
  void initState() {
    super.initState();
    final every = widget.every;
    if (every != null) _timer = Timer.periodic(every, (_) => _refresh());
    _listener = AppLifecycleListener(onResume: _resume);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refresh();
        _announce();
      }
    });
  }

  void _resume() {
    // A suspended app ran no midnight timer: take the day first.
    ref.read(localDayProvider.notifier).renew();
    _refresh();
    _announce();
  }

  /// The announcements of our server (D53), in the background and after the
  /// feed refresh was started: never awaited, failures silent (S6). Not on
  /// the periodic tick: a desktop window asks on open and resume only.
  void _announce() {
    try {
      unawaited(
        ref
            .read(announcementsControllerProvider.notifier)
            .refresh(lang: Localizations.maybeLocaleOf(context)?.languageCode),
      );
    } on Object {
      // S6: nothing here may break the app.
    }
  }

  /// Starts the refresh once what is stored reached the screens (T2 of
  /// `odd/tasks/build-23.md`): the first read of every podcast and episode is
  /// the biggest query of a start, and a refresh running at the same time
  /// writes to the same connection and takes the CPU while Home still shows an
  /// empty body. A stream that fails still lets the refresh go.
  void _refresh() {
    // Failures are recorded per podcast; nothing to tell here.
    unawaited(
      _storedRead().then<void>((_) {
        if (!mounted) return null;
        return ref
            .read(feedRefreshControllerProvider)
            .refreshAll(onlyIfStale: true)
            .then<void>((_) {}, onError: (Object _) {});
      }),
    );
  }

  /// Completes when [subscriptionsProvider] has a value or an error, or when
  /// the repository's stream closes without either (nothing will arrive: the
  /// refresh must not wait for ever). Listens itself, since a provider nobody
  /// listens to is paused and would never answer; a provider reports no close,
  /// so the stream is watched for that too (its data is ignored: it is the
  /// shared read of the provider's).
  Future<void> _storedRead() {
    final current = ref.read(subscriptionsProvider);
    if (current.hasValue || current.hasError) return Future.value();
    final done = Completer<void>();
    late final ProviderSubscription<AsyncValue<Object?>> subscription;
    late final StreamSubscription<Object?> closed;
    void finish() {
      if (done.isCompleted) return;
      done.complete();
      _gates.remove(finish);
      subscription.close();
      unawaited(closed.cancel());
    }

    _gates.add(finish);

    subscription = ref.listenManual(subscriptionsProvider, (_, next) {
      if (next.hasValue || next.hasError) finish();
    });
    closed = ref
        .read(podcastRepositoryProvider)
        .watchSubscriptions()
        .listen((_) {}, onError: (Object _) {}, onDone: finish);
    return done.future;
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final finish in [..._gates]) {
      finish();
    }
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
