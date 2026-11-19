import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../domain/podcast_download_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';

/// Download settings of one podcast (S10): automatic downloads of new
/// episodes, and how many automatic downloads to keep. Device-local.
class PodcastDownloadSettingsScreen extends ConsumerWidget {
  const PodcastDownloadSettingsScreen({super.key, required this.podcast});

  final Podcast podcast;

  Future<void> _pickKeepLimit(
    BuildContext context,
    WidgetRef ref,
    int selected,
  ) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.podcastKeepLimitTitle),
        children: [
          for (final limit in keepLimitOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(limit),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.episodeCount(limit))),
                  if (limit == selected) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) {
      await ref
          .read(podcastDownloadSettingsRepositoryProvider)
          .setKeepLimit(podcast.feedUrl, picked);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings =
        ref.watch(podcastDownloadSettingsProvider(podcast.feedUrl)).value ??
        const PodcastDownloadSettings();
    final repository = ref.read(podcastDownloadSettingsRepositoryProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.podcastDownloadSettingsTitle)),
      body: ListView(
        children: [
          ListTile(
            title: Text(podcast.title),
            subtitle: podcast.author == null ? null : Text(podcast.author!),
          ),
          SwitchListTile(
            title: Text(l10n.podcastAutoDownload),
            subtitle: Text(l10n.podcastAutoDownloadHint),
            value: settings.autoDownload,
            onChanged: (value) =>
                repository.setAutoDownload(podcast.feedUrl, value),
          ),
          ListTile(
            title: Text(l10n.podcastKeepLimit(settings.keepLimit)),
            subtitle: Text(l10n.podcastKeepLimitHint),
            onTap: () => _pickKeepLimit(context, ref, settings.keepLimit),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Text(
              l10n.podcastAutoDownloadWifiNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
