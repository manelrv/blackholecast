import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/chapter.dart';
import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/podcast_screen.dart' show formatDuration;

/// The name to show for chapter number [index] (from 0): its title, or
/// "Chapter N" when the source gave none.
String chapterLabel(AppLocalizations l10n, Chapter chapter, int index) =>
    chapter.title.isEmpty ? l10n.chapterNumber(index + 1) : chapter.title;

/// Opens the chapter list of the episode that is playing (S8).
Future<void> showChaptersSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const ChaptersSheet(),
    );

/// The chapters of the loaded episode with their start; the current one is
/// marked (and follows the playback while the list is open). Tapping a chapter
/// seeks to its start and closes the list.
class ChaptersSheet extends ConsumerWidget {
  const ChaptersSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(playbackStateProvider).value ?? PlaybackState.idle;
    final player = ref.read(episodePlayerProvider);
    final chapters = state.chapters;
    final current = chapterIndexAt(chapters, state.position);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.playerChapters,
                style: theme.textTheme.titleMedium,
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: chapters.length,
                itemBuilder: (context, index) {
                  final chapter = chapters[index];
                  final playing = index == current;
                  return ListTile(
                    selected: playing,
                    leading: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 56),
                      child: Text(
                        formatDuration(chapter.start),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    title: Text(
                      chapterLabel(l10n, chapter, index),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: playing
                        ? Semantics(
                            label: l10n.chapterNowPlaying,
                            child: const Icon(Icons.equalizer),
                          )
                        : null,
                    onTap: () {
                      player.seek(chapter.start);
                      Navigator.of(context).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
