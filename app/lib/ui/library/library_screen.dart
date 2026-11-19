import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../add_podcast/add_podcast_screen.dart';
import '../downloads/downloads_screen.dart';
import '../opml/opml_flows.dart';
import '../player/mini_player.dart';
import '../podcast/podcast_screen.dart';
import '../settings/settings_screen.dart';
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final podcasts = ref.watch(subscriptionsProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appTitle),
        actions: [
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
          : ListView(
              children: [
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
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => PodcastScreen(podcast: podcast),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
