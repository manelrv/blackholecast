import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../domain/podcast.dart';
import '../episode/episode_actions_menu.dart';
import '../../l10n/generated/app_localizations.dart';
import '../widgets/format_duration.dart' show formatDuration;
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';

enum _Action { edit, delete }

/// One bookmark: its time, its note and optionally what episode it belongs
/// to. A tap plays from that moment ([onTap] null: it cannot be played); a
/// long press, a right-click or the menu offers Edit note and Delete and,
/// when the episode is on this device ([podcast] and [episode]), the episode
/// actions (S9).
class BookmarkTile extends StatefulWidget {
  const BookmarkTile({
    super.key,
    required this.bookmark,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    this.podcastTitle,
    this.episodeTitle,
    this.podcast,
    this.episode,
    this.unavailable = false,
    this.inset = BhcSpacing.edge,
  });

  final Bookmark bookmark;
  final VoidCallback? onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// The podcast and episode the bookmark belongs to; both null inside the
  /// episode's own notes.
  final String? podcastTitle;
  final String? episodeTitle;

  /// The stored podcast and episode of the bookmark, when both are on this
  /// device: they add the episode actions to the menu.
  final Podcast? podcast;
  final Episode? episode;

  /// The episode is not stored on this device.
  final bool unavailable;

  /// Space before the time: the screen edge, or 0 inside a padded sheet.
  final double inset;

  @override
  State<BookmarkTile> createState() => _BookmarkTileState();
}

class _BookmarkTileState extends State<BookmarkTile> {
  final _menu = GlobalKey<PopupMenuButtonState<_Action>>();

  /// Opens the menu: the merged one (own items first, then the episode
  /// actions) when the episode is known, else the button's own.
  void _open(BuildContext context, WidgetRef ref, {Offset? at}) {
    final podcast = widget.podcast;
    final episode = widget.episode;
    if (podcast == null || episode == null) {
      _menu.currentState?.showButtonMenu();
      return;
    }
    final l10n = AppLocalizations.of(context);
    unawaited(
      showEpisodeActionsMenu(
        context,
        ref,
        podcast: podcast,
        episode: episode,
        at: at,
        leading: [
          EpisodeMenuItem(
            label: l10n.bookmarkEditNote,
            onSelected: widget.onEdit,
          ),
          EpisodeMenuItem(
            label: l10n.bookmarkDelete,
            onSelected: widget.onDelete,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final b = widget.bookmark;
    final time = formatDuration(b.position);
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final merged = widget.podcast != null && widget.episode != null;
    return Consumer(
      builder: (context, ref, _) => InkWell(
        onTap: widget.onTap,
        onLongPress: () => _open(context, ref),
        onSecondaryTapUp: (details) => merged
            ? _open(context, ref, at: details.globalPosition)
            : _open(context, ref),
        child: Semantics(
          label: widget.onTap == null ? null : l10n.episodeNotesPlayFrom(time),
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              start: widget.inset,
              top: BhcSpacing.sm,
              bottom: BhcSpacing.sm,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 64,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      time,
                      key: const ValueKey('bookmark-time'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: BhcTypography.of(context).display,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: widget.onTap == null
                            ? colors.muted
                            : colors.text,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (b.note.isNotEmpty)
                        Text(
                          b.note,
                          key: const ValueKey('bookmark-note'),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: colors.text,
                          ),
                        ),
                      if (widget.episodeTitle != null)
                        Text(
                          widget.episodeTitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      if (widget.podcastTitle != null)
                        Text(
                          widget.podcastTitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      if (widget.unavailable)
                        Text(l10n.bookmarkUnavailable, style: muted),
                    ],
                  ),
                ),
                KeyedSubtree(
                  key: const ValueKey('bookmark-menu'),
                  child: merged
                      ? Builder(
                          builder: (context) => IconButton(
                            tooltip: l10n.moreOptions,
                            icon: Icon(
                              Icons.more_vert,
                              size: 20,
                              color: colors.muted,
                            ),
                            onPressed: () => _open(context, ref),
                          ),
                        )
                      : PopupMenuButton<_Action>(
                          key: _menu,
                          tooltip: l10n.moreOptions,
                          icon: Icon(
                            Icons.more_vert,
                            size: 20,
                            color: colors.muted,
                          ),
                          onSelected: (action) => switch (action) {
                            _Action.edit => widget.onEdit(),
                            _Action.delete => widget.onDelete(),
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: _Action.edit,
                              child: Text(l10n.bookmarkEditNote),
                            ),
                            PopupMenuItem(
                              value: _Action.delete,
                              child: Text(l10n.bookmarkDelete),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
