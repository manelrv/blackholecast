import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/feed/feed_fetcher.dart';
import '../../domain/download.dart';
import '../../domain/episode_order.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/feed_refresh.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart'
    show PodcastNotSubscribedException, normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/mini_player.dart';
import 'podcast_settings_screen.dart';
import '../settings/settings_screen.dart';
import '../widgets/feed_error_message.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_control.dart';

enum _MenuAction { settings, unsubscribe }

enum _EpisodeAction { playNext, addLast, deleteDownload, archive, unarchive }

/// A subscribed podcast and its episodes, in listening order.
class PodcastScreen extends ConsumerStatefulWidget {
  const PodcastScreen({super.key, required Podcast podcast})
    : _initial = podcast;

  /// The podcast as it was when the screen opened; the screen follows the
  /// stored one (a refresh changes its episodes) and falls back to this.
  final Podcast _initial;

  @override
  ConsumerState<PodcastScreen> createState() => _PodcastScreenState();
}

class _PodcastScreenState extends ConsumerState<PodcastScreen> {
  /// The "Show archived" filter: lists only the archived episodes (S24).
  bool _showArchived = false;

  /// Episodes swiped away and being archived: gone from the list at once,
  /// before the stored state says so (a dismissed row must leave the tree).
  /// A guid leaves the set as soon as the stored state shows it archived, or
  /// the archive failed.
  final _swiped = <String>{};

  /// Swipe: archives the episode and offers to undo it.
  Future<void> _archiveBySwipe(Podcast podcast, Episode episode) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final states = ref.read(episodeStateRepositoryProvider);
    setState(() => _swiped.add(episode.guid));
    try {
      await states.archive(podcast.feedUrl, episode.guid);
    } catch (_) {
      if (mounted) setState(() => _swiped.remove(episode.guid));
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
              await states.unarchive(podcast.feedUrl, episode.guid);
              if (mounted) setState(() => _swiped.remove(episode.guid));
            },
          ),
        ),
      );
  }

  /// Pull-to-refresh: fetches this feed again; a failure shows its message.
  Future<void> _refresh(
    BuildContext context,
    WidgetRef ref,
    Podcast podcast,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(feedRefreshControllerProvider).refresh(podcast.feedUrl);
    } on FeedFetchException catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(feedErrorMessage(l10n, e.kind))));
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.feedErrorNetwork)));
    }
  }

  /// A swipe archives an episode of the normal list; the archived list has no
  /// swipe (Unarchive is in the episode menu).
  Widget _withSwipe(Podcast podcast, Episode episode, Widget tile) {
    if (_showArchived) return tile;
    return Dismissible(
      key: ValueKey('archive-${episode.guid}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: Theme.of(context).colorScheme.secondaryContainer,
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: const Icon(Icons.archive_outlined),
      ),
      onDismissed: (_) => unawaited(_archiveBySwipe(podcast, episode)),
      child: tile,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final initialKey = normalizeFeedUrl(widget._initial.feedUrl);
    // The snapshot the screen opened with stands in until the subscriptions
    // have loaded; after that the stored podcast is the truth, and a podcast
    // that is not in the loaded list was removed elsewhere.
    final subscriptions = ref.watch(subscriptionsProvider).value;
    Podcast? stored;
    for (final p in subscriptions ?? const <Podcast>[]) {
      if (normalizeFeedUrl(p.feedUrl) == initialKey) stored = p;
    }
    if (subscriptions != null && stored == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l10n.podcastRemoved, textAlign: TextAlign.center),
          ),
        ),
      );
    }
    final podcast = stored ?? widget._initial;
    final problem = ref.watch(refreshProblemProvider(podcast.feedUrl)).value;
    final states0 =
        ref.watch(episodeStatesProvider(podcast.feedUrl)).value ?? const {};
    // The optimistic hidden set only bridges the gap until the stored state
    // shows the episode archived; from then on the stored state decides, so a
    // later unarchive (filter, player menu, sync) brings the episode back.
    _swiped.removeWhere((guid) => states0[guid]?.archived ?? false);
    // Archived episodes are hidden, or, with the filter on, the only ones.
    final episodes = sortEpisodes(podcast.episodes, podcast.type).where((e) {
      final archived =
          (states0[e.guid]?.archived ?? false) ||
          (!_showArchived && _swiped.contains(e.guid));
      return archived == _showArchived;
    }).toList();
    final onEpisodeTap = ref.watch(episodeTapProvider);
    final states = states0;
    final feed = normalizeFeedUrl(podcast.feedUrl);
    final downloads =
        ref.watch(podcastDownloadsProvider(podcast.feedUrl)).value ?? const {};
    final queued = {
      for (final entry in ref.watch(queueProvider).value ?? const [])
        if (normalizeFeedUrl(entry.podcast.feedUrl) == feed) entry.episode.guid,
    };
    return Scaffold(
      bottomNavigationBar: const MiniPlayer(),
      appBar: AppBar(
        actions: [
          PopupMenuButton<_MenuAction>(
            tooltip: l10n.moreOptions,
            onSelected: (action) async {
              final navigator = Navigator.of(context);
              switch (action) {
                case _MenuAction.settings:
                  await navigator.push(
                    MaterialPageRoute<void>(
                      builder: (_) => PodcastSettingsScreen(podcast: podcast),
                    ),
                  );
                case _MenuAction.unsubscribe:
                  await ref
                      .read(podcastRepositoryProvider)
                      .unsubscribe(podcast.feedUrl);
                  navigator.pop();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _MenuAction.settings,
                child: Text(l10n.podcastMenuSettings),
              ),
              PopupMenuItem(
                value: _MenuAction.unsubscribe,
                child: Text(l10n.unsubscribe),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(context, ref, podcast),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (problem != null)
              _RefreshProblemNotice(problem: problem, feedUrl: podcast.feedUrl),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CoverImage(url: podcast.imageUrl, size: 96),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          podcast.title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (podcast.author != null) Text(podcast.author!),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilterChip(
                  label: Text(l10n.podcastShowArchived),
                  selected: _showArchived,
                  onSelected: (on) => setState(() => _showArchived = on),
                ),
              ),
            ),
            if (_showArchived && episodes.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.podcastNoArchived,
                  textAlign: TextAlign.center,
                ),
              ),
            for (final episode in episodes)
              _withSwipe(
                podcast,
                episode,
                _EpisodeTile(
                  key: ValueKey(episode.guid),
                  podcast: podcast,
                  episode: episode,
                  state: states[episode.guid] ?? const EpisodeState(),
                  queued: queued.contains(episode.guid),
                  download: downloads[episode.guid],
                  onTap: () => onEpisodeTap(podcast, episode),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Why the last refresh failed. For a private feed that refuses the stored
/// login, or whose saved login cannot be read, it offers to sign in again.
class _RefreshProblemNotice extends ConsumerWidget {
  const _RefreshProblemNotice({required this.problem, required this.feedUrl});

  final RefreshProblem problem;
  final Uri feedUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final signInOffered =
        problem == RefreshProblem.unauthorized ||
        problem == RefreshProblem.loginUnreadable;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (problem) {
            RefreshProblem.unauthorized => l10n.refreshUnauthorizedNotice,
            RefreshProblem.loginUnreadable => l10n.refreshLoginUnreadableNotice,
            RefreshProblem.failed => l10n.refreshFailedNotice,
          }, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (signInOffered)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => _SignInDialog(feedUrl: feedUrl),
                ),
                child: Text(l10n.refreshSignIn),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for the username and password again and refreshes with them. Closes
/// when the refresh works; shows the error and stays open when it does not.
class _SignInDialog extends ConsumerStatefulWidget {
  const _SignInDialog({required this.feedUrl});

  final Uri feedUrl;

  @override
  ConsumerState<_SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends ConsumerState<_SignInDialog> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  FeedFetchErrorKind? _error;
  bool _removed = false;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _removed = false;
    });
    FeedFetchErrorKind? error;
    var removed = false;
    try {
      await ref
          .read(feedRefreshControllerProvider)
          .refresh(
            widget.feedUrl,
            credentials: FeedCredentials(
              username: _username.text,
              password: _password.text,
            ),
          );
    } on FeedFetchException catch (e) {
      error = e.kind;
    } on PodcastNotSubscribedException {
      removed = true;
    } catch (_) {
      error = FeedFetchErrorKind.network;
    }
    if (!mounted) return;
    if (error == null && !removed) {
      navigator.pop();
    } else {
      setState(() {
        _busy = false;
        _error = error;
        _removed = removed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    return AlertDialog(
      title: Text(l10n.refreshSignInTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _username,
            enabled: !_busy,
            autocorrect: false,
            autofillHints: const [AutofillHints.username],
            decoration: InputDecoration(labelText: l10n.usernameLabel),
          ),
          TextField(
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(labelText: l10n.passwordLabel),
          ),
          if (error != null || _removed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error == null
                    ? l10n.podcastRemoved
                    : feedErrorMessage(l10n, error),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.dialogCancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l10n.refreshSignIn),
        ),
      ],
    );
  }
}

/// One episode row: tap plays it; the ⋮ button and a long press open the
/// menu that queues it (S4); a marker shows that it is queued.
class _EpisodeTile extends ConsumerStatefulWidget {
  const _EpisodeTile({
    super.key,
    required this.podcast,
    required this.episode,
    required this.state,
    required this.queued,
    required this.download,
    required this.onTap,
  });

  final Podcast podcast;
  final Episode episode;
  final EpisodeState state;
  final bool queued;

  /// Null when the episode is not downloaded.
  final EpisodeDownload? download;
  final VoidCallback onTap;

  @override
  ConsumerState<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends ConsumerState<_EpisodeTile> {
  final _menu = GlobalKey<PopupMenuButtonState<_EpisodeAction>>();

  Future<void> _onAction(_EpisodeAction action) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (action == _EpisodeAction.deleteDownload) {
      await ref
          .read(downloadManagerProvider)
          .delete(widget.podcast.feedUrl, widget.episode.guid);
      return;
    }
    if (action == _EpisodeAction.archive ||
        action == _EpisodeAction.unarchive) {
      final states = ref.read(episodeStateRepositoryProvider);
      await (action == _EpisodeAction.archive
          ? states.archive(widget.podcast.feedUrl, widget.episode.guid)
          : states.unarchive(widget.podcast.feedUrl, widget.episode.guid));
      return;
    }
    final queue = ref.read(queueRepositoryProvider);
    final message = switch (action) {
      _EpisodeAction.playNext => l10n.queueAddedNext,
      _EpisodeAction.addLast => l10n.queueAddedLast,
      _EpisodeAction.deleteDownload ||
      _EpisodeAction.archive ||
      _EpisodeAction.unarchive => '',
    };
    await switch (action) {
      _EpisodeAction.playNext => queue.playNext(widget.podcast, widget.episode),
      _EpisodeAction.addLast => queue.addLast(widget.podcast, widget.episode),
      _EpisodeAction.deleteDownload ||
      _EpisodeAction.archive ||
      _EpisodeAction.unarchive => Future<void>.value(),
    };
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final playing = ref.watch(playbackStateProvider).value;
    final wait = downloadWait(
      widget.download,
      ref.watch(networkTypeProvider).value,
    );
    // S3: the episode that plays is not in the queue, and cannot be queued.
    final isCurrent =
        playing?.episode?.guid == widget.episode.guid &&
        playing?.podcast != null &&
        normalizeFeedUrl(playing!.podcast!.feedUrl) ==
            normalizeFeedUrl(widget.podcast.feedUrl);
    return ListTile(
      title: Text(widget.episode.title),
      subtitle: _EpisodeDetails(
        episode: widget.episode,
        state: widget.state,
        download: widget.download,
        wait: wait,
        overMobile: downloadsOverMobile(
          widget.download,
          ref.watch(networkTypeProvider).value,
        ),
        onOpenSettings: () => openSettingsAtDownloads(context),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.queued && !isCurrent)
            Icon(
              Icons.queue_music,
              size: 20,
              semanticLabel: l10n.episodeQueued,
            ),
          DownloadControl(
            download: widget.download,
            wait: wait,
            onDownload: () => unawaited(
              ref
                  .read(downloadManagerProvider)
                  .enqueue(widget.podcast, widget.episode),
            ),
            onCancel: () => unawaited(
              ref
                  .read(downloadManagerProvider)
                  .cancel(widget.podcast.feedUrl, widget.episode.guid),
            ),
            onRetry: () => unawaited(
              ref
                  .read(downloadManagerProvider)
                  .retry(widget.podcast.feedUrl, widget.episode.guid),
            ),
          ),
          if (!isCurrent)
            PopupMenuButton<_EpisodeAction>(
              key: _menu,
              tooltip: l10n.episodeOptions,
              onSelected: _onAction,
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _EpisodeAction.playNext,
                  child: Text(l10n.episodeMenuPlayNext),
                ),
                PopupMenuItem(
                  value: _EpisodeAction.addLast,
                  child: Text(l10n.episodeMenuAddLast),
                ),
                if (widget.download?.status == DownloadStatus.downloaded)
                  PopupMenuItem(
                    value: _EpisodeAction.deleteDownload,
                    child: Text(l10n.episodeMenuDeleteDownload),
                  ),
                if (widget.state.archived)
                  PopupMenuItem(
                    value: _EpisodeAction.unarchive,
                    child: Text(l10n.episodeMenuUnarchive),
                  )
                else
                  PopupMenuItem(
                    value: _EpisodeAction.archive,
                    child: Text(l10n.episodeMenuArchive),
                  ),
              ],
            ),
        ],
      ),
      onTap: widget.onTap,
      onLongPress: () => _menu.currentState?.showButtonMenu(),
    );
  }
}

class _EpisodeDetails extends StatelessWidget {
  const _EpisodeDetails({
    required this.episode,
    required this.state,
    required this.download,
    required this.wait,
    required this.overMobile,
    required this.onOpenSettings,
  });

  final Episode episode;
  final EpisodeState state;
  final EpisodeDownload? download;
  final DownloadWait? wait;
  final bool overMobile;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = _label(l10n, episode);
    final date = episode.publishedAt;
    final duration = episode.duration;
    final status = overMobile
        ? l10n.episodeDownloadUsingMobileData
        : downloadStatusText(l10n, download, wait: wait);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) Text(label),
        Wrap(
          spacing: 12,
          children: [
            if (date != null) Text(l10n.episodeDate(date)),
            if (duration != null) Text(formatDuration(duration)),
          ],
        ),
        ..._progress(context, l10n),
        if (status != null)
          Text(
            status,
            style: download?.status == DownloadStatus.failed
                ? TextStyle(color: Theme.of(context).colorScheme.error)
                : null,
          ),
        // Automatic downloads are Wi-Fi only by design: the mobile data
        // switch is not what they wait for, so no warning about it.
        if (wait == DownloadWait.wifi && !(download?.auto ?? false))
          MobileDataOffNotice(onOpenSettings: onOpenSettings),
      ],
    );
  }

  /// The played marker, or the progress of an episode that was started.
  List<Widget> _progress(BuildContext context, AppLocalizations l10n) {
    if (state.played) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Icon(
            Icons.check_circle,
            size: 18,
            semanticLabel: l10n.episodePlayed,
          ),
        ),
      ];
    }
    final position = state.position;
    if (position <= Duration.zero) return const [];
    final duration = episode.duration;
    if (duration == null || duration <= Duration.zero) {
      return [Text(l10n.episodeListened(formatDuration(position)))];
    }
    final fraction = (position.inMilliseconds / duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    final left = duration - position;
    final minutes = left <= Duration.zero ? 1 : (left.inSeconds / 60).ceil();
    return [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: LinearProgressIndicator(
          value: fraction,
          semanticsLabel: l10n.episodeProgress,
        ),
      ),
      Text(l10n.episodeRemaining(minutes)),
    ];
  }

  static String? _label(AppLocalizations l10n, Episode episode) {
    final display = episode.numberDisplay;
    if (display != null && display.isNotEmpty) return display;
    final season = episode.season;
    final number = episode.number;
    final text = number == null ? null : _formatNumber(number);
    if (season != null && text != null) {
      return l10n.episodeSeasonNumber(season, text);
    }
    if (text != null) return l10n.episodeNumber(text);
    if (season != null) return l10n.episodeSeason(season);
    return null;
  }

  static String _formatNumber(double n) =>
      n == n.truncateToDouble() ? n.toInt().toString() : n.toString();
}

/// `1:02:03` for an hour or more, `5:09` below.
String formatDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${d.inMinutes}:${two(s)}';
}
