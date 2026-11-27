import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_detail_screen.dart';
import '../settings/settings_screen.dart';
import '../widgets/download_control.dart';
import '../widgets/format_bytes.dart';
import '../widgets/screen_header.dart';

/// Every download, grouped by podcast (S8): podcasts with unfinished
/// downloads first, then alphabetical; inside a podcast the unfinished ones
/// first. Shows the space used, opens the episode detail on tap, deletes by swipe or menu and
/// has "Delete all" behind a confirmation.
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

enum _RowAction { delete }

class _Group {
  _Group(this.feed, this.podcast, this.rows);

  final Uri feed;
  final Podcast? podcast;
  final List<EpisodeDownload> rows;

  bool get unfinished => rows.any((d) => d.status != DownloadStatus.downloaded);
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  /// Rows swiped away: they leave the tree in the same frame, before the
  /// manager has reported the deletion.
  final _dismissed = <String>{};

  static String _id(EpisodeDownload d) =>
      '${normalizeFeedUrl(d.feedUrl)}|${d.guid}';

  List<_Group> _groups(
    List<EpisodeDownload> downloads,
    List<Podcast> podcasts,
  ) {
    final byFeed = {for (final p in podcasts) normalizeFeedUrl(p.feedUrl): p};
    final rows = <Uri, List<EpisodeDownload>>{};
    for (final d in downloads) {
      if (_dismissed.contains(_id(d))) continue;
      (rows[normalizeFeedUrl(d.feedUrl)] ??= []).add(d);
    }
    final groups = [
      for (final e in rows.entries)
        _Group(e.key, byFeed[e.key], [
          // The manager lists newest first; keep that inside each half.
          ...e.value.where((d) => d.status != DownloadStatus.downloaded),
          ...e.value.where((d) => d.status == DownloadStatus.downloaded),
        ]),
    ];
    String title(_Group g) => (g.podcast?.title ?? '').toLowerCase();
    groups.sort((a, b) {
      if (a.unfinished != b.unfinished) return a.unfinished ? -1 : 1;
      final byTitle = title(a).compareTo(title(b));
      return byTitle != 0
          ? byTitle
          : a.feed.toString().compareTo(b.feed.toString());
    });
    return groups;
  }

  Future<void> _delete(EpisodeDownload d) async {
    final id = _id(d);
    setState(() => _dismissed.add(id));
    try {
      await ref.read(downloadManagerProvider).delete(d.feedUrl, d.guid);
    } catch (_) {
      if (mounted) setState(() => _dismissed.remove(id));
    }
  }

  Future<void> _deleteAll(int count) async {
    final l10n = AppLocalizations.of(context);
    final manager = ref.read(downloadManagerProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.downloadsDeleteAllTitle),
        content: Text(l10n.downloadsDeleteAllBody(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.downloadsDeleteAll),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await manager.deleteAll();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final downloads = ref.watch(downloadsProvider).value ?? const [];
    final podcasts = ref.watch(subscriptionsProvider).value ?? const [];
    final bytes = ref.watch(downloadedBytesProvider).value ?? 0;
    // Swiped rows that the manager no longer lists are done.
    final listed = {for (final d in downloads) _id(d)};
    _dismissed.retainAll(listed);
    final groups = _groups(downloads, podcasts);
    final count = downloads.length;
    final content = groups.isEmpty && count == 0
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.download_for_offline_outlined, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    l10n.downloadsEmpty,
                    style: Theme.of(context).textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.downloadsEmptyHint, textAlign: TextAlign.center),
                ],
              ),
            ),
          )
        : ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text(
                  l10n.downloadsTotalSize(formatBytes(bytes, locale)),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              for (final group in groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                  child: Text(
                    group.podcast?.title ?? l10n.downloadsUnknownPodcast,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                for (final d in group.rows)
                  _DownloadTile(
                    key: ValueKey(_id(d)),
                    download: d,
                    podcast: group.podcast,
                    onDelete: () => _delete(d),
                  ),
              ],
            ],
          );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ScreenHeader(
              title: l10n.downloadsTitle,
              titleKey: const ValueKey('downloads-title'),
              actions: [
                if (count > 0)
                  IconButton(
                    tooltip: l10n.downloadsDeleteAll,
                    icon: const Icon(Icons.delete_sweep),
                    onPressed: () => unawaited(_deleteAll(count)),
                  ),
              ],
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

class _DownloadTile extends ConsumerWidget {
  const _DownloadTile({
    super.key,
    required this.download,
    required this.podcast,
    required this.onDelete,
  });

  final EpisodeDownload download;
  final Podcast? podcast;
  final Future<void> Function() onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final manager = ref.read(downloadManagerProvider);
    final podcast = this.podcast;
    final episode = podcast?.episodes
        .where((e) => e.guid == download.guid)
        .firstOrNull;
    final network = ref.watch(networkTypeProvider).value;
    final wait = downloadWait(download, network);
    final overMobile = downloadsOverMobile(download, network);
    final detail = download.status == DownloadStatus.downloaded
        ? formatBytes(download.bytes, locale)
        : downloadStatusText(l10n, download, progress: true, wait: wait);
    final failed = download.status == DownloadStatus.failed;
    return Dismissible(
      key: ValueKey('dismiss-${download.feedUrl}|${download.guid}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: Theme.of(context).colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Icon(
          Icons.delete,
          color: Theme.of(context).colorScheme.onErrorContainer,
        ),
      ),
      onDismissed: (_) => unawaited(onDelete()),
      child: ListTile(
        title: Text(episode?.title ?? l10n.downloadsUnknownEpisode),
        subtitle: detail == null
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    detail,
                    style: failed
                        ? TextStyle(color: Theme.of(context).colorScheme.error)
                        : null,
                  ),
                  if (overMobile) Text(l10n.episodeDownloadUsingMobileData),
                  // Automatic downloads are Wi-Fi only by design: no warning
                  // about the mobile data switch.
                  if (wait == DownloadWait.wifi && !download.auto)
                    MobileDataOffNotice(
                      onOpenSettings: () => openSettingsAtDownloads(context),
                    ),
                ],
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (download.status != DownloadStatus.downloaded)
              DownloadControl(
                download: download,
                wait: wait,
                onDownload: () {},
                onCancel: () =>
                    unawaited(manager.cancel(download.feedUrl, download.guid)),
                onRetry: () =>
                    unawaited(manager.retry(download.feedUrl, download.guid)),
              ),
            PopupMenuButton<_RowAction>(
              tooltip: l10n.episodeOptions,
              onSelected: (_) => unawaited(onDelete()),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _RowAction.delete,
                  child: Text(l10n.episodeMenuDeleteDownload),
                ),
              ],
            ),
          ],
        ),
        onTap: podcast == null || episode == null
            ? null
            : () => unawaited(openEpisodeDetail(context, podcast, episode)),
      ),
    );
  }
}
