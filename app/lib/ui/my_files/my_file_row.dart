import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart' show EpisodeState;
import '../../domain/local_files.dart';
import '../../domain/my_files_view.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../episode/episode_notes_parts.dart' show isLoadedEpisode;
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';
import '../widgets/format_duration.dart';
import 'local_file_cover.dart';
import 'my_file_actions.dart';

/// One file of My files: cover, title, artist and album, duration, a progress
/// bar while in progress or "Played". Tap plays it in the normal player, from
/// its saved position.
class MyFileRow extends ConsumerWidget {
  const MyFileRow({
    super.key,
    required this.file,
    required this.state,
    this.keyPrefix = 'my-file',
  });

  final LocalFile file;

  /// The saved listening state; null when never touched.
  final EpisodeState? state;

  /// Prefix of the row's key (`<prefix>-<id>`); the "Will be deleted soon"
  /// section shows the same file again and uses its own.
  final String keyPrefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final status = localFileStatus(state);
    final duration = file.duration;
    final fraction =
        status == LocalFileStatus.inProgress &&
            duration != null &&
            duration > Duration.zero
        ? (state!.position.inMilliseconds / duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : null;
    final artist = _nonBlank(file.artist);
    final album = _nonBlank(file.album);
    // An episode matched from a followed podcast has the podcast as both
    // (S15): say it once.
    final tags = [
      ?artist,
      if (album != null && !_sameText(artist, album)) album,
    ].join(' · ');
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return InkWell(
      key: ValueKey('$keyPrefix-${file.id}'),
      customBorder: BhcShapes.of(context).border(BhcShapes.of(context).row),
      onTap: () => ref.read(episodeTapProvider)(file.podcast, file.episode),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 76),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.sm,
          ),
          child: Row(
            children: [
              LocalFileCover(
                path: file.coverPath,
                url: file.coverUrl,
                size: 56,
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: BhcTypography.of(context).display,
                        fontSize: 15,
                        height: 1.25,
                        fontWeight: BhcType.medium,
                      ),
                    ),
                    if (tags.isNotEmpty)
                      Text(
                        tags,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (duration != null)
                          Text(formatDuration(duration), style: small),
                        if (status == LocalFileStatus.played) ...[
                          if (duration != null) const SizedBox(width: 8),
                          Icon(Icons.check, size: 15, color: colors.text),
                          const SizedBox(width: 4),
                          Text(
                            l10n.myFilesRowPlayed,
                            style: small?.copyWith(
                              color: colors.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (fraction != null) ...[
                      const SizedBox(height: 6),
                      Semantics(
                        label: l10n.episodeProgress,
                        value: '${(fraction * 100).round()}%',
                        child: ExcludeSemantics(
                          child: LinearProgressIndicator(
                            value: fraction,
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(
                              BhcShapes.of(context).bar,
                            ),
                            color: theme.colorScheme.primary,
                            backgroundColor: colors.ringTrack,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<MyFileAction>(
                tooltip: l10n.myFilesOptions,
                onSelected: (action) =>
                    unawaited(runMyFileAction(context, ref, file, action)),
                itemBuilder: (_) => [
                  // The file that plays now is not queued (S3).
                  if (!isLoadedEpisode(
                    ref.read(playbackStateProvider).value,
                    file.podcast,
                    file.episode,
                  )) ...[
                    PopupMenuItem(
                      value: MyFileAction.playNext,
                      child: Text(l10n.episodeMenuPlayNext),
                    ),
                    PopupMenuItem(
                      value: MyFileAction.addLast,
                      child: Text(l10n.episodeMenuAddLast),
                    ),
                  ],
                  PopupMenuItem(
                    value: status == LocalFileStatus.played
                        ? MyFileAction.markUnplayed
                        : MyFileAction.markPlayed,
                    child: Text(
                      status == LocalFileStatus.played
                          ? l10n.episodeMenuMarkUnplayed
                          : l10n.episodeMenuMarkPlayed,
                    ),
                  ),
                  if (file.ivooxLookupId != null)
                    PopupMenuItem(
                      value: MyFileAction.lookUpIvoox,
                      child: Text(l10n.myFilesLookUpIvoox),
                    ),
                  PopupMenuItem(
                    value: MyFileAction.rename,
                    child: Text(l10n.myFilesRename),
                  ),
                  PopupMenuItem(
                    value: MyFileAction.delete,
                    child: Text(l10n.myFilesDelete),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String? _nonBlank(String? text) {
  final trimmed = text?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Equal ignoring case and runs of whitespace.
bool _sameText(String? a, String? b) =>
    a != null &&
    b != null &&
    a.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase() ==
        b.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
