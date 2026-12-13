import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'bhc_app_bar.dart';
import 'download_request.dart';

/// The selection of episodes of a list screen: whether selection mode is on
/// and which episodes are picked, in the order they were picked. Screens own
/// one and rebuild on change; what is acted on is always the picked episodes
/// that are shown (see [SelectionItem]).
class EpisodeSelection extends ChangeNotifier {
  final _picked = <EpisodeRef>{};
  var _active = false;

  /// Whether selection mode is on (it can be on with nothing picked).
  bool get active => _active;

  bool contains(EpisodeRef ref) => _picked.contains(ref);

  /// Turns selection mode on, optionally with one episode picked.
  void start([EpisodeRef? first]) {
    _active = true;
    if (first != null) _picked.add(first);
    notifyListeners();
  }

  void toggle(EpisodeRef ref) {
    if (!_picked.remove(ref)) _picked.add(ref);
    notifyListeners();
  }

  void selectAll(Iterable<EpisodeRef> refs) {
    _picked.addAll(refs);
    notifyListeners();
  }

  /// Leaves selection mode and forgets the picks.
  void exit() {
    if (!_active && _picked.isEmpty) return;
    _active = false;
    _picked.clear();
    notifyListeners();
  }
}

/// One shown episode with what the bulk actions need to know about it.
class SelectionItem {
  const SelectionItem({
    required this.podcast,
    required this.episode,
    required this.state,
    required this.download,
  });

  final Podcast podcast;
  final Episode episode;
  final EpisodeState state;

  /// Null when the episode is not downloaded.
  final EpisodeDownload? download;

  EpisodeRef get ref => EpisodeRef(podcast.feedUrl, episode.guid);

  bool get downloaded => download?.status == DownloadStatus.downloaded;
}

/// The app bar of selection mode: Cancel, "N selected", Select all.
class SelectionAppBar extends StatelessWidget implements PreferredSizeWidget {
  const SelectionAppBar({
    super.key,
    required this.count,
    required this.onCancel,
    required this.onSelectAll,
  });

  final int count;
  final VoidCallback onCancel;
  final VoidCallback onSelectAll;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return BhcAppBar(
      automaticallyImplyLeading: false,
      leadingWidth: 96,
      leading: TextButton(
        key: const ValueKey('selection-cancel'),
        onPressed: onCancel,
        child: Text(l10n.dialogCancel),
      ),
      title: Text(
        l10n.selectionCount(count),
        key: const ValueKey('selection-title'),
      ),
      actions: [
        TextButton(
          key: const ValueKey('selection-select-all'),
          onPressed: onSelectAll,
          child: Text(l10n.selectionSelectAll),
        ),
      ],
    );
  }
}

/// The check circle at the start of a row in selection mode: text colour,
/// never amber (accent rule).
class SelectionCheck extends StatelessWidget {
  const SelectionCheck({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return Icon(
      selected ? Icons.check_circle : Icons.radio_button_unchecked,
      color: colors.text,
      size: 24,
    );
  }
}

enum _Bulk {
  playNext,
  addLast,
  download,
  deleteDownload,
  markPlayed,
  markUnplayed,
  archive,
  unarchive,
}

/// The bottom bar of selection mode. Every action applies to [items] (the
/// selected episodes that are shown, in the shown order), then calls [onDone]
/// (which leaves selection mode) and shows a SnackBar saying what happened,
/// with Undo for mark played / unplayed and archive / unarchive (queue adds
/// and downloads have none). An action that does not apply to any of the items is
/// disabled.
class SelectionActionBar extends ConsumerStatefulWidget {
  const SelectionActionBar({
    super.key,
    required this.items,
    required this.onDone,
  });

  final List<SelectionItem> items;
  final VoidCallback onDone;

  @override
  ConsumerState<SelectionActionBar> createState() => _SelectionActionBarState();
}

class _SelectionActionBarState extends ConsumerState<SelectionActionBar> {
  var _running = false;

  List<SelectionItem> get items => widget.items;

  bool _enabled(_Bulk action, EpisodeRef? current) => switch (action) {
    _Bulk.playNext || _Bulk.addLast => items.any((i) => i.ref != current),
    _Bulk.download => items.any((i) => i.download == null),
    _Bulk.deleteDownload => items.any((i) => i.downloaded),
    _Bulk.markPlayed => items.any((i) => !i.state.played),
    _Bulk.markUnplayed => items.any((i) => i.state.played),
    _Bulk.archive => items.any((i) => !i.state.archived),
    _Bulk.unarchive => items.any((i) => i.state.archived),
  };

  Future<void> _run(_Bulk action) async {
    if (_running) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // Everything is read before the first await: leaving selection mode
    // disposes this widget.
    final states = ref.read(episodeStateRepositoryProvider);
    final downloads = ref.read(downloadManagerProvider);
    final queue = ref.read(queueRepositoryProvider);
    final playing = ref.read(playbackStateProvider).value;
    final snapshot = List.of(items);
    final onDone = widget.onDone;
    final current = _currentRef(playing?.podcast, playing?.episode);
    if (!_enabled(action, current)) return;
    setState(() => _running = true);

    String? message;
    Future<void> Function()? undo;
    try {
      switch (action) {
        case _Bulk.playNext || _Bulk.addLast:
          // Episodes already in Up Next are left where they are.
          final before = await ref.read(queueProvider.future);
          final queueable = [
            for (final i in snapshot)
              if (i.ref != current &&
                  !before.any((e) => e.isFor(i.podcast, i.episode)))
                i,
          ];
          if (action == _Bulk.playNext) {
            // Last first, so the shown order ends up at the front.
            for (final i in queueable.reversed) {
              await queue.playNext(i.podcast, i.episode);
            }
            message = l10n.selectionQueuedNext(queueable.length);
          } else {
            for (final i in queueable) {
              await queue.addLast(i.podcast, i.episode);
            }
            message = l10n.selectionQueuedLast(queueable.length);
          }
        case _Bulk.download:
          // A podcast that is not followed is asked about once.
          final stored = <Uri, Podcast?>{};
          for (final i in snapshot.where((i) => i.download == null)) {
            final feed = normalizeFeedUrl(i.podcast.feedUrl);
            if (!stored.containsKey(feed)) {
              stored[feed] = mounted
                  ? await followToDownload(context, ref, i.podcast)
                  : null;
            }
            final podcast = stored[feed];
            if (podcast != null) await downloads.enqueue(podcast, i.episode);
          }
        case _Bulk.deleteDownload:
          for (final i in snapshot.where((i) => i.downloaded)) {
            await downloads.delete(i.podcast.feedUrl, i.episode.guid);
          }
        case _Bulk.markPlayed || _Bulk.markUnplayed:
          final played = action == _Bulk.markPlayed;
          final changed = [
            for (final i in snapshot)
              if (i.state.played != played) i,
          ];
          for (final i in changed) {
            if (played) {
              await states.markPlayed(i.podcast.feedUrl, i.episode.guid);
            } else {
              await states.markUnplayed(i.podcast.feedUrl, i.episode.guid);
            }
          }
          message = played
              ? l10n.selectionMarkedPlayed(changed.length)
              : l10n.selectionMarkedUnplayed(changed.length);
          undo = () async {
            for (final i in changed) {
              await states.restoreState(
                i.podcast.feedUrl,
                i.episode.guid,
                i.state,
              );
            }
          };
        case _Bulk.archive || _Bulk.unarchive:
          final archive = action == _Bulk.archive;
          final changed = [
            for (final i in snapshot)
              if (i.state.archived != archive) i,
          ];
          for (final i in changed) {
            await (archive
                ? states.archive(i.podcast.feedUrl, i.episode.guid)
                : states.unarchive(i.podcast.feedUrl, i.episode.guid));
          }
          message = archive
              ? l10n.selectionArchived(changed.length)
              : l10n.selectionUnarchived(changed.length);
          undo = () async {
            for (final i in changed) {
              await (archive
                  ? states.unarchive(i.podcast.feedUrl, i.episode.guid)
                  : states.archive(i.podcast.feedUrl, i.episode.guid));
            }
          };
      }
    } on Object {
      if (!mounted) return;
      onDone();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.selectionActionFailed)));
      return;
    }

    if (!mounted) return;
    onDone();
    if (message == null) return;
    final undoAction = undo;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: undoAction == null
              ? null
              : SnackBarAction(
                  label: l10n.episodeArchivedUndo,
                  onPressed: () => unawaited(undoAction()),
                ),
        ),
      );
  }

  static EpisodeRef? _currentRef(Podcast? podcast, Episode? episode) =>
      podcast == null || episode == null
      ? null
      : EpisodeRef(normalizeFeedUrl(podcast.feedUrl), episode.guid);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    final playing = ref.watch(playbackStateProvider).value;
    final current = _currentRef(playing?.podcast, playing?.episode);
    // Both show for a mixed selection (a view that includes archived
    // episodes); Archive alone when nothing is archived or picked.
    final showUnarchive = items.any((i) => i.state.archived);
    final showArchive = items.isEmpty || items.any((i) => !i.state.archived);
    Widget button(_Bulk action, IconData icon, String label) => TextButton.icon(
      key: ValueKey('bulk-${action.name}'),
      onPressed: !_running && _enabled(action, current)
          ? () => unawaited(_run(action))
          : null,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.hairline)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: BhcSpacing.sm,
              vertical: BhcSpacing.xs,
            ),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: BhcSpacing.xs,
              children: [
                button(
                  _Bulk.playNext,
                  Icons.playlist_play,
                  l10n.episodeMenuPlayNext,
                ),
                button(
                  _Bulk.addLast,
                  Icons.playlist_add,
                  l10n.episodeMenuAddLast,
                ),
                button(
                  _Bulk.download,
                  Icons.download_outlined,
                  l10n.episodeDownload,
                ),
                button(
                  _Bulk.deleteDownload,
                  Icons.delete_outline,
                  l10n.episodeMenuDeleteDownload,
                ),
                button(
                  _Bulk.markPlayed,
                  Icons.check_circle_outline,
                  l10n.episodeMenuMarkPlayed,
                ),
                button(
                  _Bulk.markUnplayed,
                  Icons.radio_button_unchecked,
                  l10n.episodeMenuMarkUnplayed,
                ),
                if (showUnarchive)
                  button(
                    _Bulk.unarchive,
                    Icons.unarchive_outlined,
                    l10n.episodeMenuUnarchive,
                  ),
                if (showArchive)
                  button(
                    _Bulk.archive,
                    Icons.archive_outlined,
                    l10n.episodeMenuArchive,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
