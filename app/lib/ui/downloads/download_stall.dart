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
/// peek still counts as open).
final appForegroundProvider = NotifierProvider<AppForeground, bool>(
  AppForeground.new,
);

class AppForeground extends Notifier<bool> with WidgetsBindingObserver {
  static bool _open(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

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

/// Whether [download] has been running with no bytes for
/// [downloadStallTimeout]. The count starts when the download shows this
/// state and while the app is open with a network; any change of the download
/// (bytes, status), of the network or of the lifecycle starts it again. It is
/// a family on the download value, so a changed download is a new count.
final downloadStalledProvider = StreamProvider.autoDispose
    .family<bool, EpisodeDownload>((ref, download) {
      final network = ref.watch(networkTypeProvider).value;
      final foreground = ref.watch(appForegroundProvider);
      final controller = StreamController<bool>()..add(false);
      ref.onDispose(controller.close);
      final counting =
          foreground &&
          download.bytes == 0 &&
          (download.status == DownloadStatus.queued ||
              download.status == DownloadStatus.downloading) &&
          network != null &&
          network != NetworkType.none &&
          downloadWait(download, network) == null;
      if (counting) {
        final timer = Timer(downloadStallTimeout, () => controller.add(true));
        ref.onDispose(timer.cancel);
      }
      return controller.stream;
    });

/// Whether [download] shows the stalled status now; watches only the
/// downloads that could stall.
bool watchDownloadStalled(WidgetRef ref, EpisodeDownload? download) {
  if (download == null ||
      download.bytes > 0 ||
      (download.status != DownloadStatus.queued &&
          download.status != DownloadStatus.downloading)) {
    return false;
  }
  return ref.watch(downloadStalledProvider(download)).value ?? false;
}
