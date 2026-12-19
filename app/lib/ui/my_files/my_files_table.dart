import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_state_repository.dart' show EpisodeState;
import '../../domain/local_files.dart';
import '../../domain/my_files_view.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';
import '../widgets/format_duration.dart';
import 'local_file_cover.dart';
import 'my_file_row.dart';

const double _cover = 48;
const double _durationWidth = 64;
const double _statusWidth = 130;
const double _addedWidth = 96;
const double _menuWidth = 48;
const double _gap = 14;

/// The table is as wide as its screen; under this width (the content beside
/// the sidebar and the Now Playing column of a 1200 dp window) the "Added"
/// column is left out so the title keeps its room.
const double _addedMinWidth = 720;

/// The columns of the table, shared by its header and its rows (artboard 04:
/// title with artist and album under it, duration, status, added).
Widget _columns({
  required bool showAdded,
  required Widget cover,
  required Widget title,
  required Widget duration,
  required Widget status,
  required Widget added,
  required Widget menu,
}) => Row(
  children: [
    SizedBox(width: _cover, child: cover),
    const SizedBox(width: _gap),
    Expanded(child: title),
    const SizedBox(width: _gap),
    SizedBox(width: _durationWidth, child: duration),
    const SizedBox(width: _gap),
    SizedBox(width: _statusWidth, child: status),
    if (showAdded) ...[
      const SizedBox(width: _gap),
      SizedBox(width: _addedWidth, child: added),
    ],
    SizedBox(width: _menuWidth, child: menu),
  ],
);

/// The heading row of the table (artboard 04, desktop). Only a visual aid: the
/// rows say what each part is.
class MyFilesTableHeader extends StatelessWidget {
  const MyFilesTableHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: colors.muted,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.2,
    );
    Widget heading(String text, {TextAlign? align}) =>
        Text(text.toUpperCase(), style: style, textAlign: align, maxLines: 1);
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.hairline)),
        ),
        child: SizedBox(
          height: 34,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
            child: LayoutBuilder(
              builder: (context, box) => _columns(
                showAdded: box.maxWidth >= _addedMinWidth,
                cover: const SizedBox.shrink(),
                title: heading(l10n.myFilesColumnTitle),
                duration: heading(l10n.myFilesColumnDuration),
                status: heading(l10n.myFilesColumnStatus),
                added: heading(l10n.myFilesColumnAdded),
                menu: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One file of My files as a row of the desktop table: title (with Played or
/// the progress bar), artist and album, duration and the day it was added.
/// Tap plays it; the ⋮ menu is the list's.
class MyFileTableRow extends ConsumerWidget {
  const MyFileTableRow({super.key, required this.file, required this.state});

  final LocalFile file;

  /// The saved listening state; null when never touched.
  final EpisodeState? state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final status = localFileStatus(state);
    final duration = file.duration;
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final tags = localFileTags(file);
    return InkWell(
      key: ValueKey('my-file-${file.id}'),
      customBorder: BhcShapes.of(context).border(BhcShapes.of(context).row),
      onTap: () => ref.read(episodeTapProvider)(file.podcast, file.episode),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BhcSpacing.edge,
            vertical: BhcSpacing.sm,
          ),
          child: LayoutBuilder(
            builder: (context, box) => _columns(
              showAdded: box.maxWidth >= _addedMinWidth,
              cover: LocalFileCover(
                path: file.coverPath,
                url: file.coverUrl,
                size: _cover,
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: BhcTypography.of(context).display,
                      fontSize: 14.5,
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
                ],
              ),
              duration: Text(
                duration == null ? '' : formatDuration(duration),
                style: small,
              ),
              status: _Status(
                status: status,
                duration: duration,
                position: state?.position,
              ),
              added: Text(
                DateFormat.yMMMd(locale).format(file.addedAt.toLocal()),
                style: small,
              ),
              menu: MyFileMenuButton(file: file, status: status),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Status column: Played, the time left with a progress bar, or Unplayed.
class _Status extends StatelessWidget {
  const _Status({
    required this.status,
    required this.duration,
    required this.position,
  });

  final LocalFileStatus status;
  final Duration? duration;
  final Duration? position;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final total = duration;
    switch (status) {
      case LocalFileStatus.played:
        return Row(
          children: [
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
        );
      case LocalFileStatus.inProgress:
        final done = position ?? Duration.zero;
        final fraction = total != null && total > Duration.zero
            ? (done.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0)
            : null;
        final left = total == null ? null : total - done;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (left != null)
              Text(
                l10n.episodeRemaining(
                  (left.inSeconds / 60).ceil().clamp(1, 1 << 30),
                ),
                style: small,
              )
            else
              Text(l10n.myFilesStatusInProgress, style: small),
            if (fraction != null) ...[
              const SizedBox(height: 4),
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
        );
      case LocalFileStatus.unplayed:
        return Text(l10n.myFilesStatusUnplayed, style: small);
    }
  }
}
