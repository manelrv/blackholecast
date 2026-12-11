import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/network_status.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import 'format_bytes.dart';

/// The localized reason of a failed download.
String downloadFailureText(AppLocalizations l10n, DownloadFailure? failure) =>
    switch (failure) {
      DownloadFailure.network => l10n.downloadFailureNetwork,
      DownloadFailure.server => l10n.downloadFailureServer,
      DownloadFailure.notFound => l10n.downloadFailureNotFound,
      DownloadFailure.storage => l10n.downloadFailureStorage,
      DownloadFailure.incomplete => l10n.downloadFailureIncomplete,
      DownloadFailure.interrupted => l10n.downloadFailureInterrupted,
      DownloadFailure.unknown || null => l10n.downloadFailureUnknown,
    };

/// Why a queued or paused download is not starting, when the app can tell.
enum DownloadWait {
  /// Wi-Fi only, and the phone is on mobile data.
  wifi,

  /// No network at all.
  network,
}

/// The reason [download] is waiting given the current [network], or null: the
/// download is not queued or paused, or the connection does not explain it
/// (Wi-Fi, other, not known yet). Without a network every pending transfer
/// waits; only a Wi-Fi-only attempt waits for Wi-Fi on mobile data.
DownloadWait? downloadWait(EpisodeDownload? download, NetworkType? network) {
  if (download == null) return null;
  if (download.status != DownloadStatus.queued &&
      download.status != DownloadStatus.paused) {
    return null;
  }
  return switch (network) {
    NetworkType.none => DownloadWait.network,
    NetworkType.mobile when download.wifiOnly => DownloadWait.wifi,
    _ => null,
  };
}

/// Whether a running download should remind the user that it uses mobile
/// data: it allows mobile data (it was not requested Wi-Fi only) and the
/// phone is on mobile data now.
bool downloadsOverMobile(EpisodeDownload? download, NetworkType? network) =>
    download != null &&
    download.status == DownloadStatus.downloading &&
    !download.wifiOnly &&
    network == NetworkType.mobile;

/// The warning of a download that waits for Wi-Fi because mobile data
/// downloads are off, with the action that opens Settings (where the switch
/// is).
class MobileDataOffNotice extends StatelessWidget {
  const MobileDataOffNotice({super.key, required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.episodeDownloadMobileDataOff,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 36),
              alignment: AlignmentDirectional.centerStart,
            ),
            onPressed: onOpenSettings,
            child: Text(l10n.episodeDownloadOpenSettings),
          ),
        ),
      ],
    );
  }
}

/// One line that says where a download stands, or null when the control
/// alone says it (not downloaded) or a size is shown instead (downloaded).
/// [progress] adds the percent of a running download. [stalled] (see
/// `downloadStalledProvider`) says the server does not respond; it only
/// applies to a queued or running download that is not waiting for the
/// network.
String? downloadStatusText(
  AppLocalizations l10n,
  EpisodeDownload? download, {
  bool progress = false,
  DownloadWait? wait,
  bool stalled = false,
}) => switch (download?.status) {
  DownloadStatus.queued ||
  DownloadStatus.paused when wait != null => _waitText(l10n, wait),
  DownloadStatus.queued ||
  DownloadStatus.downloading when stalled => l10n.episodeDownloadStalled,
  DownloadStatus.queued => l10n.episodeDownloadQueued,
  DownloadStatus.paused => l10n.episodeDownloadPaused,
  DownloadStatus.failed => l10n.downloadFailedReason(
    downloadFailureText(l10n, download!.failure),
  ),
  DownloadStatus.downloading when progress => l10n.episodeDownloadProgress(
    _percent(download!),
  ),
  _ => null,
};

String _waitText(AppLocalizations l10n, DownloadWait wait) => switch (wait) {
  DownloadWait.wifi => l10n.episodeDownloadWaitingWifi,
  DownloadWait.network => l10n.episodeDownloadWaitingNetwork,
};

String _waitCancelText(AppLocalizations l10n, DownloadWait wait) =>
    switch (wait) {
      DownloadWait.wifi => l10n.episodeDownloadWaitingWifiCancel,
      DownloadWait.network => l10n.episodeDownloadWaitingNetworkCancel,
    };

int _percent(EpisodeDownload download) =>
    ((download.progress ?? 0) * 100).floor();

/// The button of an episode's download state (S8): download, a progress ring
/// that cancels, a pause indicator that cancels, a check, or retry.
class DownloadControl extends StatelessWidget {
  const DownloadControl({
    super.key,
    required this.download,
    required this.onDownload,
    required this.onCancel,
    required this.onRetry,
    this.wait,
  });

  /// Null when the episode is not downloaded.
  final EpisodeDownload? download;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  /// Why a queued or paused download is not starting, when known (see
  /// [downloadWait]); it only changes the wording of the tooltip.
  final DownloadWait? wait;

  static const _density = VisualDensity.compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final d = download;
    switch (d?.status) {
      case null:
        return IconButton(
          visualDensity: _density,
          tooltip: l10n.episodeDownload,
          icon: const Icon(Icons.download_outlined),
          onPressed: onDownload,
        );
      case DownloadStatus.queued || DownloadStatus.downloading:
        final running = d!.status == DownloadStatus.downloading;
        final waiting = wait;
        return IconButton(
          visualDensity: _density,
          tooltip: waiting != null && !running
              ? _waitCancelText(l10n, waiting)
              : l10n.episodeDownloadCancel,
          onPressed: onCancel,
          icon: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  value: running ? d.progress : null,
                  // Thin, round-capped arc over a faint track: a thick square
                  // arc looks jagged at 1x (non-Retina displays).
                  strokeWidth: 2,
                  strokeCap: StrokeCap.round,
                  backgroundColor: BhcColors.of(context).hairline,
                  semanticsLabel: running
                      ? l10n.episodeDownloadProgress(_percent(d))
                      : waiting != null
                      ? _waitText(l10n, waiting)
                      : l10n.episodeDownloadQueued,
                ),
              ),
              const Icon(Icons.close, size: 12),
            ],
          ),
        );
      case DownloadStatus.paused:
        return IconButton(
          visualDensity: _density,
          tooltip: wait != null
              ? _waitCancelText(l10n, wait!)
              : l10n.episodeDownloadPausedCancel,
          icon: const Icon(Icons.pause_circle_outline),
          onPressed: onCancel,
        );
      case DownloadStatus.downloaded:
        return SizedBox(
          width: 40,
          height: 40,
          child: Icon(
            Icons.download_done,
            color: Theme.of(context).colorScheme.primary,
            semanticLabel: l10n.episodeDownloadedSize(
              formatBytes(d!.bytes, Localizations.localeOf(context).toString()),
            ),
          ),
        );
      case DownloadStatus.failed:
        return IconButton(
          visualDensity: _density,
          tooltip: l10n.episodeDownloadRetry,
          icon: Icon(Icons.refresh, color: Theme.of(context).colorScheme.error),
          onPressed: onRetry,
        );
    }
  }
}
