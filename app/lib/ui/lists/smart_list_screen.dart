import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/download.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/smart_list.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../podcast/episode_row.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/episode_selection.dart';
import 'smart_list_editor_screen.dart';
import 'smart_list_labels.dart';

enum _MenuAction { delete }

/// One smart list (S4): name with its colour marker, "12 episodes · 8 h 40
/// min", Play all (the one amber control), Edit and a ⋯ menu with Delete, then
/// the episodes as rows like the podcast screen's (with the podcast name,
/// since a list mixes podcasts). A swipe archives; the long-press menu is the
/// row's.
class SmartListScreen extends ConsumerStatefulWidget {
  const SmartListScreen({super.key, required this.listId});

  final String listId;

  @override
  ConsumerState<SmartListScreen> createState() => _SmartListScreenState();
}

class _SmartListScreenState extends ConsumerState<SmartListScreen> {
  /// Episodes swiped away and being archived, gone from the list at once
  /// (a dismissed row must leave the tree before the stored state says so).
  final _swiped = <EpisodeRef>{};

  final _selection = EpisodeSelection();

  @override
  void initState() {
    super.initState();
    _selection.addListener(_onSelection);
  }

  void _onSelection() => setState(() {});

  @override
  void dispose() {
    _selection
      ..removeListener(_onSelection)
      ..dispose();
    super.dispose();
  }

  Future<void> _archiveBySwipe(SmartListEpisode item) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final states = ref.read(episodeStateRepositoryProvider);
    final feed = item.podcast.feedUrl;
    final guid = item.episode.guid;
    setState(() => _swiped.add(item.ref));
    try {
      await states.archive(feed, guid);
    } catch (_) {
      if (mounted) setState(() => _swiped.remove(item.ref));
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.episodeArchived),
          action: SnackBarAction(
            label: l10n.episodeArchivedUndo,
            onPressed: () async {
              await states.unarchive(feed, guid);
              if (mounted) setState(() => _swiped.remove(item.ref));
            },
          ),
        ),
      );
  }

  /// Play all: the queue becomes the list's episodes after the first, in
  /// order, and the first one plays. A queue that has items is only replaced
  /// after a confirmation.
  Future<void> _playAll(List<SmartListEpisode> episodes) async {
    if (episodes.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final queue = ref.read(queueRepositoryProvider);
    final queued = (await ref.read(queueProvider.future)).length;
    if (!mounted) return;
    if (queued > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.smartListReplaceQueueTitle),
          content: Text(l10n.smartListReplaceQueueBody(queued)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.dialogCancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.smartListReplaceQueueConfirm),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final play = ref.read(episodeTapProvider);
    await queue.clear();
    for (final item in episodes.skip(1)) {
      await queue.addLast(item.podcast, item.episode);
    }
    play(episodes.first.podcast, episodes.first.episode);
  }

  Future<void> _delete(SmartList list) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.smartListDeleteTitle),
        content: Text(l10n.smartListDeleteBody(list.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.dialogCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.smartListDeleteConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final navigator = Navigator.of(context);
    await ref.read(smartListRepositoryProvider).delete(list.id);
    if (mounted) navigator.pop();
  }

  void _edit(SmartList list) => unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => SmartListEditorScreen(list: list)),
    ),
  );

  Widget _header(
    BuildContext context,
    SmartList list,
    SmartListTotals totals,
    List<SmartListEpisode> episodes,
  ) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: BhcSpacing.edge,
            end: BhcSpacing.edge,
            top: BhcSpacing.sm,
          ),
          child: Row(
            children: [
              Semantics(
                label: smartListColourName(l10n, list.colour),
                child: SmartListMarker(
                  key: const ValueKey('smart-list-screen-marker'),
                  colour: list.colour,
                  size: 12,
                ),
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    list.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.displayMedium?.copyWith(
                      fontSize: 28,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.xs,
            BhcSpacing.edge,
            BhcSpacing.md,
          ),
          child: Text(
            smartListSummary(
              l10n,
              count: totals.count,
              total: totals.total,
              unknown: totals.unknown,
            ),
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: FilledButton.icon(
            onPressed: episodes.isEmpty ? null : () => _playAll(episodes),
            icon: const Icon(Icons.play_arrow),
            label: Text(l10n.smartListPlayAll),
          ),
        ),
        const SizedBox(height: BhcSpacing.md),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final list = ref
        .watch(smartListsProvider)
        .value
        ?.where((l) => l.id == widget.listId)
        .firstOrNull;
    if (list == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    final all =
        ref.watch(smartListEpisodesProvider(list.id)).value ??
        const <SmartListEpisode>[];
    final episodes = [
      for (final e in all)
        if (!_swiped.contains(e.ref)) e,
    ];
    final totals = totalsOf(episodes);
    final states =
        ref.watch(allEpisodeStatesProvider).value ??
        const <EpisodeRef, EpisodeState>{};
    // A swiped episode that the stored state shows archived is out anyway.
    _swiped.removeWhere((r) => states[r]?.archived ?? false);
    final downloads = {
      for (final d
          in ref.watch(downloadsProvider).value ?? const <EpisodeDownload>[])
        EpisodeRef(d.feedUrl, d.guid): d,
    };
    final queued = {
      for (final q in ref.watch(queueProvider).value ?? const [])
        EpisodeRef(q.podcast.feedUrl, q.episode.guid),
    };
    final onTap = ref.watch(episodeTapProvider);
    final selecting = _selection.active;
    final shown = [
      for (final e in episodes)
        if (_selection.contains(e.ref))
          SelectionItem(
            podcast: e.podcast,
            episode: e.episode,
            state: states[e.ref] ?? const EpisodeState(),
            download: downloads[e.ref],
          ),
    ];
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selection.exit();
      },
      child: Scaffold(
        appBar: selecting
            ? SelectionAppBar(
                count: shown.length,
                onCancel: _selection.exit,
                onSelectAll: () =>
                    _selection.selectAll([for (final e in episodes) e.ref]),
              )
            : AppBar(
                actions: [
                  IconButton(
                    tooltip: l10n.episodeSelect,
                    icon: const Icon(Icons.checklist),
                    onPressed: _selection.start,
                  ),
                  IconButton(
                    tooltip: l10n.smartListEdit,
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _edit(list),
                  ),
                  PopupMenuButton<_MenuAction>(
                    key: const ValueKey('smart-list-menu'),
                    tooltip: l10n.moreOptions,
                    onSelected: (_) => unawaited(_delete(list)),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _MenuAction.delete,
                        child: Text(l10n.smartListDelete),
                      ),
                    ],
                  ),
                ],
              ),
        bottomNavigationBar: selecting
            ? SelectionActionBar(items: shown, onDone: _selection.exit)
            : null,
        body: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: episodes.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) return _header(context, list, totals, episodes);
            if (index == episodes.length + 1) {
              return episodes.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(BhcSpacing.xl),
                      child: Text(
                        l10n.smartListEmpty,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    )
                  : const SizedBox(height: BhcSpacing.xl);
            }
            final item = episodes[index - 1];
            final ref = item.ref;
            final row = EpisodeRow(
              key: ValueKey('smart-list-episode-${item.episode.guid}'),
              podcast: item.podcast,
              episode: item.episode,
              state: states[ref] ?? const EpisodeState(),
              queued: queued.contains(ref),
              download: downloads[ref],
              showPodcast: true,
              onPlay: () => onTap(item.podcast, item.episode),
              selected: selecting ? _selection.contains(ref) : null,
              onSelect: () => _selection.start(ref),
              onToggle: () => _selection.toggle(ref),
            );
            // With "include archived" the row stays after an archive: no swipe;
            // nor in selection mode.
            if (list.definition.includeArchived || selecting) return row;
            return Dismissible(
              key: ValueKey('archive-${ref.feedUrl}-${ref.guid}'),
              direction: DismissDirection.endToStart,
              background: Container(
                color: theme.colorScheme.secondaryContainer,
                alignment: AlignmentDirectional.centerEnd,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: const Icon(Icons.archive_outlined),
              ),
              onDismissed: (_) => unawaited(_archiveBySwipe(item)),
              child: row,
            );
          },
        ),
      ),
    );
  }
}
