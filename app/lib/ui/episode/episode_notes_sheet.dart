import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_list.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/plain_text.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/timestamps.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/episode_parts.dart' show episodeLength;

/// Whether [episode] has notes worth a "Notes" button.
bool hasEpisodeNotes(Episode episode) =>
    (episode.description ?? '').trim().isNotEmpty;

/// Opens the notes of [episode] of [podcast].
Future<void> showEpisodeNotesSheet(
  BuildContext context,
  Podcast podcast,
  Episode episode,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => EpisodeNotesSheet(podcast: podcast, episode: episode),
);

/// The notes of an episode as plain text: title, podcast, "date · length",
/// the description (HTML stripped, entities decoded) and a Play / Resume
/// button. A time in the text (see [findTimestamps]) is a link: it seeks when
/// this episode is the loaded one, otherwise plays the episode from there.
class EpisodeNotesSheet extends ConsumerStatefulWidget {
  const EpisodeNotesSheet({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  ConsumerState<EpisodeNotesSheet> createState() => _EpisodeNotesSheetState();
}

class _EpisodeNotesSheetState extends ConsumerState<EpisodeNotesSheet> {
  late final String _notes;
  late final List<TimestampMatch> _times;
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _notes = plainTextFromHtml(widget.episode.description ?? '').trim();
    final length = widget.episode.duration;
    _times = findTimestamps(
      _notes,
      within: length != null && length > Duration.zero ? length : null,
    );
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  bool _isLoaded(PlaybackState? state) {
    final podcast = state?.podcast;
    return state?.episode?.guid == widget.episode.guid &&
        podcast != null &&
        normalizeFeedUrl(podcast.feedUrl) ==
            normalizeFeedUrl(widget.podcast.feedUrl);
  }

  void _playFrom(Duration time) {
    final state = ref.read(playbackStateProvider).value;
    if (_isLoaded(state)) {
      unawaited(ref.read(episodePlayerProvider).seek(time));
    } else {
      ref.read(episodePlayFromProvider)(widget.podcast, widget.episode, time);
    }
  }

  TextSpan _notesSpan(AppLocalizations l10n, TextStyle? style, Color color) {
    final children = <InlineSpan>[];
    var at = 0;
    for (final m in _times) {
      if (m.start > at) {
        children.add(TextSpan(text: _notes.substring(at, m.start)));
      }
      final written = _notes.substring(m.start, m.end);
      final recognizer = TapGestureRecognizer()
        ..onTap = () => _playFrom(m.time);
      _recognizers.add(recognizer);
      children.add(
        TextSpan(
          text: written,
          semanticsLabel: l10n.episodeNotesPlayFrom(written),
          recognizer: recognizer,
          style: TextStyle(
            color: color,
            decoration: TextDecoration.underline,
            decorationColor: color,
          ),
        ),
      );
      at = m.end;
    }
    if (at < _notes.length) children.add(TextSpan(text: _notes.substring(at)));
    return TextSpan(style: style, children: children);
  }

  @override
  Widget build(BuildContext context) {
    // The recognizers belong to the spans of this build.
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final podcast = widget.podcast;
    final episode = widget.episode;
    // Booleans only, so position ticks do not rebuild the sheet.
    final (loaded, playing, loadedStarted) = ref.watch(
      playbackStateProvider.select((v) {
        final state = v.value;
        final isLoaded = _isLoaded(state);
        return (
          isLoaded,
          isLoaded && state!.playing,
          isLoaded && state!.position > Duration.zero,
        );
      }),
    );
    final saved =
        ref
            .watch(episodeStatesProvider(podcast.feedUrl))
            .value?[episode.guid] ??
        const EpisodeState();
    final started = loaded
        ? loadedStarted
        : !saved.played && saved.position > Duration.zero;
    final length = episode.duration;
    final meta = [
      if (episode.publishedAt != null) l10n.episodeDate(episode.publishedAt!),
      if (length != null && length > Duration.zero) episodeLength(l10n, length),
    ].join(' · ');
    final VoidCallback onPressed;
    final String label;
    if (playing) {
      label = l10n.playerPause;
      onPressed = () => unawaited(ref.read(episodePlayerProvider).pause());
    } else if (loaded) {
      label = started ? l10n.episodeNotesResume : l10n.playerPlay;
      onPressed = () => unawaited(ref.read(episodePlayerProvider).resume());
    } else {
      label = started ? l10n.episodeNotesResume : l10n.playerPlay;
      onPressed = () => ref.read(episodeTapProvider)(podcast, episode);
    }
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.fromSTEB(
        BhcSpacing.edge,
        0,
        BhcSpacing.edge,
        BhcSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            displayEpisodeTitle(podcast.title, episode.title),
            style: theme.textTheme.headlineMedium,
          ),
          Padding(
            padding: const EdgeInsets.only(top: BhcSpacing.xs),
            child: Text(
              podcast.title,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
            ),
          ),
          if (meta.isNotEmpty)
            Text(
              meta,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: BhcSpacing.md),
            child: FilledButton(
              key: const ValueKey('episode-notes-play'),
              onPressed: onPressed,
              child: Text(label),
            ),
          ),
          if (_notes.isEmpty)
            Text(
              l10n.episodeNotesEmpty,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
            )
          else
            Text.rich(
              _notesSpan(
                l10n,
                theme.textTheme.bodyLarge?.copyWith(color: colors.text),
                colors.text,
              ),
              key: const ValueKey('episode-notes-text'),
            ),
        ],
      ),
    );
  }
}
