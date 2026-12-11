import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/download.dart';
import '../../domain/network_status.dart';
import '../../state/providers.dart';
import '../widgets/download_control.dart' show downloadWait;

/// How long a running download may receive no bytes, with the app open and a
/// network, before its status says the server does not respond (I28). The
/// download is never cancelled or failed because of it.
const downloadStallTimeout = Duration(seconds: 60);

/// Whether the app is in the foreground (resumed or inactive: an app-switcher
/// peek still counts as open). An unknown lifecycle (a cold start, possibly
/// launched in the background for audio) is not open until the app resumes.
final appForegroundProvider = NotifierProvider<AppForeground, bool>(
  AppForeground.new,
);

class AppForeground extends Notifier<bool> with WidgetsBindingObserver {
  static bool _open(AppLifecycleState? state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  @override
  bool build() {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    ref.onDispose(() => binding.removeObserver(this));
    return _open(binding.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      this.state = _open(state);
}

String _stallKey(EpisodeDownload d) => '${d.feedUrl}\n${d.guid}';

/// The downloads that have shown 0 bytes for [downloadStallTimeout] while
/// the app is open with a network (the keys of [_stallKey]). The count of
/// each download lives here, outside any widget, so leaving a screen and
/// coming back does not restart it. A download's count ends, and its entry
/// and timer go, as soon as it receives bytes, leaves the queued/downloading
/// states, waits for the network or Wi-Fi, is gone, or the app is not open
/// or has no network; it then starts again from zero.
final downloadStallProvider = NotifierProvider<DownloadStall, Set<String>>(
  DownloadStall.new,
);

class DownloadStall extends Notifier<Set<String>> {
  final _timers = <String, Timer>{};
  var _stalled = <String>{};

  @override
  Set<String> build() {
    ref.onDispose(() {
      for (final timer in _timers.values) {
        timer.cancel();
      }
      _timers.clear();
    });
    // Listened to, not watched: a rebuild would drop the running counts.
    void sync(Object? _, Object? _) => state = _reconcile();
    ref.listen(downloadsProvider, sync);
    ref.listen(networkTypeProvider, sync);
    ref.listen(appForegroundProvider, sync);
    return _reconcile();
  }

  /// Brings the timers to the downloads that count now; returns the stalled
  /// ones among them.
  Set<String> _reconcile() {
    final downloads = ref.read(downloadsProvider).value;
    // Before the first list nothing is known: keep what is counted.
    if (downloads == null) return _stalled;
    final network = ref.read(networkTypeProvider).value;
    final foreground = ref.read(appForegroundProvider);
    final counting = <String>{};
    if (foreground && network != null && network != NetworkType.none) {
      for (final d in downloads) {
        if (d.bytes == 0 &&
            (d.status == DownloadStatus.queued ||
                d.status == DownloadStatus.downloading) &&
            downloadWait(d, network) == null) {
          counting.add(_stallKey(d));
        }
      }
    }
    for (final key in _timers.keys.toList()) {
      if (!counting.contains(key)) _timers.remove(key)!.cancel();
    }
    for (final key in counting) {
      if (_stalled.contains(key)) continue;
      _timers.putIfAbsent(
        key,
        () => Timer(downloadStallTimeout, () {
          _timers.remove(key);
          _stalled = {..._stalled, key};
          state = _stalled;
        }),
      );
    }
    return _stalled = _stalled.where(counting.contains).toSet();
  }
}

/// Whether [download] shows the stalled status now; watches only the
/// downloads that could stall.
bool watchDownloadStalled(WidgetRef ref, EpisodeDownload? download) {
  if (download == null ||
      download.bytes > 0 ||
      (download.status != DownloadStatus.queued &&
          download.status != DownloadStatus.downloading)) {
    return false;
  }
  final key = _stallKey(download);
  return ref.watch(downloadStallProvider.select((s) => s.contains(key)));
}
