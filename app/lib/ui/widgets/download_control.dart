import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../l10n/generated/app_localizations.dart';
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

/// One line that says where a download stands, or null when the control
/// alone says it (not downloaded) or a size is shown instead (downloaded).
/// [progress] adds the percent of a running download.
String? downloadStatusText(
  AppLocalizations l10n,
  EpisodeDownload? download, {
  bool progress = false,
}) => switch (download?.status) {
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
  });

  /// Null when the episode is not downloaded.
  final EpisodeDownload? download;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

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
        return IconButton(
          visualDensity: _density,
          tooltip: l10n.episodeDownloadCancel,
          onPressed: onCancel,
          icon: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  value: running ? d.progress : null,
                  strokeWidth: 2.5,
                  semanticsLabel: running
                      ? l10n.episodeDownloadProgress(_percent(d))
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
          tooltip: l10n.episodeDownloadPausedCancel,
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
