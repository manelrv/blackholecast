import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/feed_refresh.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../add_podcast/add_podcast_screen.dart';
import '../downloads/downloads_screen.dart';
import 'continue_listening_row.dart';
import '../history/history_screen.dart';
import '../opml/opml_flows.dart';
import '../player/mini_player.dart';
import '../podcast/podcast_screen.dart';
import '../settings/settings_screen.dart';
import '../stats/stats_screen.dart';
import '../widgets/cover_image.dart';

/// Home screen: the user's subscriptions.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  Future<void> _add(BuildContext context) async {
    final navigator = Navigator.of(context);
    final added = await navigator.push<Podcast>(
      MaterialPageRoute(builder: (_) => const AddPodcastScreen()),
    );
    if (added != null) {
      await navigator.push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: added)),
      );
    }
  }

  /// Pull-to-refresh: refreshes every feed now, whatever the last refresh
  /// time, and says how many could not be updated.
  Future<void> _refresh(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final RefreshSummary summary;
    try {
      summary = await ref.read(feedRefreshControllerProvider).refreshAll();
    } catch (_) {
      return;
    }
    if (summary.failed == 0) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(l10n.refreshFailedFeeds(summary.failed))),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final podcasts = ref.watch(subscriptionsProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appTitle),
        actions: [
          IconButton(
            tooltip: l10n.historyTitle,
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const HistoryScreen()),
            ),
          ),
          IconButton(
            tooltip: l10n.statsTitle,
            icon: const Icon(Icons.bar_chart),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const StatsScreen()),
            ),
          ),
          IconButton(
            tooltip: l10n.downloadsTitle,
            icon: const Icon(Icons.download),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const DownloadsScreen()),
            ),
          ),
          IconButton(
            tooltip: l10n.settingsTitle,
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
      floatingActionButton: FloatingActionButton(
        tooltip: l10n.searchOrPasteUrl,
        onPressed: () => _add(context),
        child: const Icon(Icons.add),
      ),
      body: podcasts.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.homeEmptyLibrary,
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.homeEmptyLibraryHint,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () => startOpmlImport(context, ref),
                      child: Text(l10n.opmlImportAction),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _refresh(context, ref),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  const ContinueListeningRow(),
                  for (final podcast in podcasts)
                    ListTile(
                      key: ValueKey(podcast.feedUrl),
                      leading: CoverImage(url: podcast.imageUrl, size: 48),
                      title: Text(podcast.title),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (podcast.author != null) Text(podcast.author!),
                          Text(l10n.episodeCount(podcast.episodes.length)),
                        ],
                      ),
                      trailing: _LoginUnreadableMarker(
                        feedUrl: podcast.feedUrl,
                      ),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => PodcastScreen(podcast: podcast),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// A small warning on a library row whose feed was skipped because its saved
/// login cannot be read (the podcast screen explains and offers to sign in).
class _LoginUnreadableMarker extends ConsumerWidget {
  const _LoginUnreadableMarker({required this.feedUrl});

  final Uri feedUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final problem = ref.watch(refreshProblemProvider(feedUrl)).value;
    if (problem != RefreshProblem.loginUnreadable) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return Tooltip(
      message: l10n.libraryLoginUnreadable,
      child: Icon(
        Icons.lock_outline,
        size: 20,
        semanticLabel: l10n.libraryLoginUnreadable,
        color: Theme.of(context).colorScheme.error,
      ),
    );
  }
}
