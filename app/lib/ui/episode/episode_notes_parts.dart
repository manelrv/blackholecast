import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/episode_player.dart';
import '../../domain/plain_text.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/timestamps.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../bookmarks/bookmark_note_sheet.dart';
import '../bookmarks/bookmark_tile.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// Bookmarks listed before "Show all".
const _collapsedBookmarks = 3;

/// Whether [episode] has notes worth a "Notes" button.
bool hasEpisodeNotes(Episode episode) =>
    (episode.description ?? '').trim().isNotEmpty;

/// Whether [state] is playing [episode] of [podcast] (loaded, playing or not).
bool isLoadedEpisode(PlaybackState? state, Podcast podcast, Episode episode) {
  final loaded = state?.podcast;
  return state?.episode?.guid == episode.guid &&
      loaded != null &&
      normalizeFeedUrl(loaded.feedUrl) == normalizeFeedUrl(podcast.feedUrl);
}

/// A time of the notes or a bookmark was tapped: seeks when that episode is
/// the loaded one, otherwise plays it from [time].
void playEpisodeFrom(
  WidgetRef ref,
  Podcast podcast,
  Episode episode,
  Duration time,
) {
  final state = ref.read(playbackStateProvider).value;
  if (isLoadedEpisode(state, podcast, episode)) {
    unawaited(ref.read(episodePlayerProvider).seek(time));
  } else {
    ref.read(episodePlayFromProvider)(podcast, episode, time);
  }
}

/// The Bookmarks section of an episode (S4): count, three bookmarks at first
/// and the rest after "Show all"; a tap plays from that moment; edit note and
/// delete (with an inline Undo for 6 seconds) are in the menu of each one.
/// Nothing shows without bookmarks (or a delete to undo).
class EpisodeBookmarksSection extends ConsumerStatefulWidget {
  const EpisodeBookmarksSection({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  ConsumerState<EpisodeBookmarksSection> createState() =>
      _EpisodeBookmarksSectionState();
}

class _EpisodeBookmarksSectionState
    extends ConsumerState<EpisodeBookmarksSection> {
  /// The bookmark just deleted, offered for Undo until [_undoTimer] fires.
  String? _undoId;
  Timer? _undoTimer;

  /// "Show all" was tapped.
  bool _expanded = false;

  @override
  void dispose() {
    _undoTimer?.cancel();
    super.dispose();
  }

  void _delete(Bookmark b) {
    unawaited(ref.read(bookmarkRepositoryProvider).delete(b.id));
    _undoTimer?.cancel();
    _undoTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _undoId = null);
    });
    setState(() => _undoId = b.id);
  }

  void _undo() {
    final id = _undoId;
    _undoTimer?.cancel();
    setState(() => _undoId = null);
    if (id != null) unawaited(ref.read(bookmarkRepositoryProvider).restore(id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final bookmarks =
        ref
            .watch(
              episodeBookmarksProvider((
                widget.podcast.feedUrl,
                widget.episode.guid,
              )),
            )
            .value ??
        const <Bookmark>[];
    if (bookmarks.isEmpty && _undoId == null) return const SizedBox.shrink();
    final shown = _expanded
        ? bookmarks
        : bookmarks.take(_collapsedBookmarks).toList();
    return Column(
      key: const ValueKey('episode-notes-bookmarks'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (bookmarks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: BhcSpacing.xs),
            child: Semantics(
              header: true,
              child: Text(
                l10n.bookmarksCount(bookmarks.length),
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
        for (final b in shown)
          BookmarkTile(
            key: ValueKey(b.id),
            bookmark: b,
            inset: 0,
            onTap: () => playEpisodeFrom(
              ref,
              widget.podcast,
              widget.episode,
              b.position,
            ),
            onEdit: () => unawaited(showBookmarkNoteSheet(context, b)),
            onDelete: () => _delete(b),
          ),
        if (bookmarks.length > shown.length)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('bookmarks-show-all'),
              onPressed: () => setState(() => _expanded = true),
              child: Text(l10n.bookmarksShowAll),
            ),
          ),
        if (_undoId != null)
          Row(
            key: const ValueKey('bookmark-undo-row'),
            children: [
              Expanded(
                child: Text(
                  l10n.bookmarkDeleted,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
              TextButton(onPressed: _undo, child: Text(l10n.bookmarkUndo)),
            ],
          ),
      ],
    );
  }
}

/// The notes of an episode as plain text (HTML stripped, entities decoded,
/// paragraph breaks kept), or a muted "no notes" line. A time in the text
/// (see [findTimestamps]) is a link: it seeks when this episode is the loaded
/// one, otherwise plays the episode from there ([playEpisodeFrom]).
class EpisodeNotesText extends ConsumerStatefulWidget {
  const EpisodeNotesText({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  ConsumerState<EpisodeNotesText> createState() => _EpisodeNotesTextState();
}

class _EpisodeNotesTextState extends ConsumerState<EpisodeNotesText> {
  late String _notes;
  late List<TimestampMatch> _times;
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _parse();
  }

  void _parse() {
    _notes = plainTextFromHtml(widget.episode.description ?? '').trim();
    final length = widget.episode.duration;
    _times = findTimestamps(
      _notes,
      within: length != null && length > Duration.zero ? length : null,
    );
  }

  @override
  void didUpdateWidget(EpisodeNotesText old) {
    super.didUpdateWidget(old);
    if (old.episode.description != widget.episode.description) _parse();
  }

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  TextSpan _span(AppLocalizations l10n, TextStyle? style, Color color) {
    final children = <InlineSpan>[];
    var at = 0;
    for (final m in _times) {
      if (m.start > at) {
        children.add(TextSpan(text: _notes.substring(at, m.start)));
      }
      final written = _notes.substring(m.start, m.end);
      final recognizer = TapGestureRecognizer()
        ..onTap = () =>
            playEpisodeFrom(ref, widget.podcast, widget.episode, m.time);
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
    if (_notes.isEmpty) {
      return Text(
        l10n.episodeNotesEmpty,
        style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
      );
    }
    return Text.rich(
      _span(
        l10n,
        theme.textTheme.bodyLarge?.copyWith(color: colors.text),
        colors.text,
      ),
      key: const ValueKey('episode-notes-text'),
    );
  }
}
