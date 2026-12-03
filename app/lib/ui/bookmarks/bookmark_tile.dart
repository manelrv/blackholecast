import 'package:material_ui/material_ui.dart';

import '../../domain/bookmark.dart';
import '../../l10n/generated/app_localizations.dart';
import '../widgets/format_duration.dart' show formatDuration;
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

enum _Action { edit, delete }

/// One bookmark: its time, its note and optionally what episode it belongs
/// to. A tap plays from that moment ([onTap] null: it cannot be played); a
/// long press or the menu offers Edit note and Delete.
class BookmarkTile extends StatefulWidget {
  const BookmarkTile({
    super.key,
    required this.bookmark,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    this.podcastTitle,
    this.episodeTitle,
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

  /// The episode is not stored on this device.
  final bool unavailable;

  /// Space before the time: the screen edge, or 0 inside a padded sheet.
  final double inset;

  @override
  State<BookmarkTile> createState() => _BookmarkTileState();
}

class _BookmarkTileState extends State<BookmarkTile> {
  final _menu = GlobalKey<PopupMenuButtonState<_Action>>();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final b = widget.bookmark;
    final time = formatDuration(b.position);
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return InkWell(
      onTap: widget.onTap,
      onLongPress: () => _menu.currentState?.showButtonMenu(),
      onSecondaryTap: () => _menu.currentState?.showButtonMenu(),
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
                      fontFamily: BhcType.display,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: widget.onTap == null ? colors.muted : colors.text,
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
                child: PopupMenuButton<_Action>(
                  key: _menu,
                  tooltip: l10n.moreOptions,
                  icon: Icon(Icons.more_vert, size: 20, color: colors.muted),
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
    );
  }
}
