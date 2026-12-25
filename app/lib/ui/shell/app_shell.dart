import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/desktop_commands.dart' show DesktopShortcuts;
import '../../app/title_bar_inset.dart' show TitleBarScope;
import '../../domain/first_run.dart';
import '../../domain/folder.dart';
import '../../domain/account_repository.dart';
import '../../domain/library_view.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../domain/shortcuts.dart';
import '../../state/auto_transcription.dart';
import '../../state/first_run.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../../state/transcribe_requests.dart';
import '../add_podcast/add_podcast_screen.dart';
import '../announcements/announcement_widgets.dart';
import '../home/home_screen.dart';
import '../episode/ivoox_preview_notice.dart';
import '../home/new_episodes.dart';
import '../library/folder_screen.dart';
import '../history/history_screen.dart';
import '../my_files/my_files_screen.dart';
import '../library/library_screen.dart';
import '../player/mini_player.dart';
import '../player/player_screen.dart';
import '../player/transcript_sheet.dart' show showTranscriptSheet;
import '../podcast/podcast_screen.dart';
import '../opml/opml_flows.dart';
import '../queue/queue_screen.dart';
import '../settings/settings_screen.dart';
import '../transcripts/generated_transcripts_screen.dart';
import '../welcome/welcome_flow.dart';
import '../whats_new/whats_new_sheet.dart';
import '../you/you_screen.dart';
import 'now_playing_column.dart';
import 'player_only_view.dart';
import 'shell_open.dart';
import 'shell_sidebar.dart';
import 'shell_top_bar.dart';
import 'window_size.dart';

/// The tabs of the navigation shell, in bar order.
enum ShellTab { home, library, upNext, search, you }

/// The (outlined, selected) icon of each tab, in [ShellTab] order.
const shellTabIcons = [
  (Icons.home_outlined, Icons.home),
  (Icons.library_music_outlined, Icons.library_music),
  (Icons.queue_music_outlined, Icons.queue_music),
  (Icons.search, Icons.search),
  (Icons.person_outline, Icons.person),
];

/// The navigation shell (S4, S2, S5): five destinations, each with its own
/// [Navigator] (so a destination keeps its pushed screens while another is
/// shown, and across layout changes), and the mini player on every
/// destination (but the Up Next root, whose Now playing card says the same).
/// The navigation follows the window width ([WindowSizeClass]): compact = a
/// bar of five tabs with the mini player above it; medium = a rail, the mini
/// player at the bottom of the content; expanded and large = the
/// [ShellSidebar] (destinations plus the folders and podcasts), which the
/// listener can fold into the rail (remembered on the device; narrower
/// windows always show the rail). At the large size, with an episode loaded,
/// the [NowPlayingColumn] shows on the right and the mini player is hidden.
///
/// Android back pops inside the current tab; at a tab root it goes to Home,
/// and from the Home root it leaves the app.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _tabs = ShellTab.values;

  final _keys = [for (final _ in _tabs) GlobalKey<NavigatorState>()];

  /// The stack of navigators: one key, so it moves between layouts with its
  /// state.
  final _contentKey = GlobalKey();
  late final _observers = [
    for (final tab in _tabs)
      _StackObserver(
        onChange: _stackChanged,
        onPush: () => _pushed(tab),
        onPop: (route) => _popped(tab, route),
      ),
  ];

  /// Per destination, the screens the top bar's Back closed, newest last:
  /// what Forward re-opens. A push of anything else empties it.
  final _forward = {for (final tab in ShellTab.values) tab: <WidgetBuilder>[]};

  /// The destination whose Back (top bar) is closing a screen, so the pop is
  /// remembered for Forward; null for every other pop.
  ShellTab? _backFrom;

  /// A Forward push is under way (it must keep the rest of the stack).
  bool _forwarding = false;

  /// Tabs shown at least once; the others are not built yet.
  final _visited = <ShellTab>{ShellTab.home};
  ShellTab _current = ShellTab.home;
  bool _refreshQueued = false;
  late final ShortcutDispatcher _dispatcher = ref.read(
    shortcutDispatcherProvider,
  );

  @override
  void initState() {
    super.initState();
    // Once the first frame built the navigators, the shortcuts that arrived
    // before (a cold start from one) run, and later ones run at once.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dispatcher.attach(_runShortcut);
    });
    unawaited(_startupChecks());
  }

  /// The welcome first; what's new does not show over it (an update that
  /// would meet the welcome shows it on the next launch). The welcome flag,
  /// read before the welcome sets it, tells an existing install from a first
  /// one, so what's new does not skip the first build that has it.
  Future<void> _startupChecks() async {
    final existing = await ref.read(welcomeRepositoryProvider).isSeen();
    if (!existing) {
      if (!mounted) return;
      // The welcome stays open until the listener leaves it: a first install
      // is recorded before it, never shown what's new.
      await checkWhatsNew(
        context,
        ref,
        existingInstall: false,
        deferShow: true,
      );
    }
    final welcomeShown = await _checkWelcome();
    if (!mounted || !existing) return;
    await checkWhatsNew(
      context,
      ref,
      existingInstall: true,
      deferShow: welcomeShown,
    );
  }

  /// First run (S2 of `odd/tasks/first-run.md`): once the library and the
  /// account are known, a fresh install shows the welcome and an existing
  /// user (subscriptions or a session) gets the flag set without seeing it.
  /// Whether it showed the welcome.
  Future<bool> _checkWelcome() async {
    final welcome = ref.read(welcomeRepositoryProvider);
    if (await welcome.isSeen()) return false;
    // Listened to while their first value is awaited: a provider nobody
    // listens to is not started by a read.
    final listening = [
      ref.listenManual(subscriptionsProvider, (_, _) {}),
      ref.listenManual(accountStateProvider, (_, _) {}),
    ];
    final List<Podcast> subscriptions;
    final AccountState account;
    try {
      subscriptions = await ref.read(subscriptionsProvider.future);
      account = await ref.read(accountStateProvider.future);
    } finally {
      for (final l in listening) {
        l.close();
      }
    }
    if (!mounted) return false;
    switch (decideWelcome(
      seen: false,
      subscriptions: subscriptions.length,
      account: account,
    )) {
      case WelcomeDecision.show:
        await showWelcome(context, ref);
        return true;
      case WelcomeDecision.markSeen:
        await welcome.markSeen();
      case WelcomeDecision.nothing:
        break;
    }
    return false;
  }

  @override
  void dispose() {
    _dispatcher.detach(_runShortcut);
    super.dispose();
  }

  /// Runs a shortcut (D29): every source reaches this through
  /// [ShortcutDispatcher.dispatch].
  Future<void> _runShortcut(ShortcutAction action) async {
    switch (action) {
      case ShortcutAction.resume:
        // A cold start may come before the lists are loaded.
        await ref.read(startedEpisodesProvider.future);
        await ref.read(subscriptionsProvider.future);
        if (!mounted) return;
        final items = ref.read(continueListeningProvider);
        _goTo(ShellTab.home);
        // Nothing started: Home, no playback.
        if (items.isEmpty) return;
        final first = items.first;
        // The path of the Continue listening card.
        ref.read(episodeTapProvider)(first.podcast, first.episode);
        unawaited(
          Navigator.of(
            context,
            rootNavigator: true,
          ).push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen())),
        );
      case ShortcutAction.player:
        // Playback is untouched: the player shows what is loaded. What is
        // over the shell closes first, so the player is not opened twice.
        final navigator = Navigator.of(context, rootNavigator: true)
          ..popUntil((r) => r.isFirst);
        unawaited(
          navigator.push<void>(
            MaterialPageRoute(builder: (_) => const PlayerScreen()),
          ),
        );
      case ShortcutAction.upNext:
        _goTo(ShellTab.upNext);
      case ShortcutAction.newEpisodes:
        _goTo(ShellTab.home);
        final clock = ref.read(homeClockProvider);
        unawaited(
          _keys[ShellTab.home.index].currentState?.push<void>(
            MaterialPageRoute(builder: (_) => NewEpisodesScreen(clock: clock)),
          ),
        );
      case ShortcutAction.home:
        _goTo(ShellTab.home);
      case ShortcutAction.library:
        _goTo(ShellTab.library);
      case ShortcutAction.you:
        _goTo(ShellTab.you);
      case ShortcutAction.settings:
        _goTo(ShellTab.you);
        // After the frame that builds the tab's navigator.
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(
            _keys[ShellTab.you.index].currentState?.push<void>(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          );
        });
      case ShortcutAction.importOpml:
        await startOpmlImport(context, ref);
      case ShortcutAction.exportOpml:
        await exportOpmlSubscriptions(context, ref);
      case ShortcutAction.search:
        _goTo(ShellTab.search);
        // After the frame that shows the tab (a hidden tab takes no focus);
        // with the unified title bar the focus goes to the bar's field.
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) ref.read(searchFocusRequestProvider.notifier).request();
        });
    }
  }

  /// A search action (or another caller of [shellOpenProvider]) wants a
  /// screen on a destination: that destination shows at its root and, once
  /// its navigator is built, the screen goes on it.
  void _runOpen(ShellOpenRequest request) {
    final tab = switch (request.tab) {
      ShellOpenTab.current => _current,
      ShellOpenTab.home => ShellTab.home,
      ShellOpenTab.library => ShellTab.library,
      ShellOpenTab.search => ShellTab.search,
      ShellOpenTab.you => ShellTab.you,
    };
    if (request.tab == ShellOpenTab.current) {
      // Close what is over the shell (the full player) and keep the tab.
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    } else {
      _goTo(tab, closeOverlays: !request.keepOverlays);
    }
    final builder = request.builder;
    if (builder == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _keys[tab.index].currentState?.push<void>(
          MaterialPageRoute(builder: builder),
        ),
      );
    });
  }

  /// Shows [tab] at its root, with nothing over the shell.
  void _goTo(ShellTab tab, {bool closeOverlays = true}) {
    if (closeOverlays) {
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    }
    _keys[tab.index].currentState?.popUntil((r) => r.isFirst);
    setState(() {
      _current = tab;
      _visited.add(tab);
    });
  }

  /// The stack of a tab changed: back handling may have to change.
  void _stackChanged() {
    if (_refreshQueued) return;
    _refreshQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _refreshQueued = false;
      if (mounted) setState(() {});
    });
  }

  NavigatorState? get _navigator => _keys[_current.index].currentState;

  void _pushed(ShellTab tab) {
    if (!_forwarding) _forward[tab]!.clear();
  }

  void _popped(ShellTab tab, Route<dynamic> route) {
    if (_backFrom == tab && route is MaterialPageRoute<dynamic>) {
      _forward[tab]!.add(route.builder);
    }
  }

  /// The top bar's Back: closes the screen on top of the current destination
  /// (through `maybePop`, like system back) and remembers it for Forward.
  void _barBack() {
    final navigator = _navigator;
    if (navigator == null || !navigator.canPop()) return;
    final tab = _current;
    _backFrom = tab;
    unawaited(navigator.maybePop().whenComplete(() => _backFrom = null));
  }

  /// The top bar's Forward: opens again the screen Back closed last.
  void _barForward() {
    final stack = _forward[_current]!;
    final navigator = _navigator;
    if (stack.isEmpty || navigator == null) return;
    final builder = stack.removeLast();
    _forwarding = true;
    unawaited(navigator.push<void>(MaterialPageRoute(builder: builder)));
    _forwarding = false;
    setState(() {});
  }

  /// The top bar's "See all results" (or Enter): the Search destination shows
  /// (its results are the answer), without touching what it had open. Typing
  /// alone does not come here: the panel answers.
  void _showSearch() {
    if (_current == ShellTab.search) return;
    setState(() {
      _current = ShellTab.search;
      _visited.add(ShellTab.search);
    });
  }

  void _select(int index) {
    final tab = _tabs[index];
    if (tab == _current) {
      // Tapping the current tab goes back to its root.
      _navigator?.popUntil((route) => route.isFirst);
      return;
    }
    setState(() {
      _current = tab;
      _visited.add(tab);
    });
  }

  void _onBack(bool didPop, Object? result) {
    if (didPop) return;
    // Back leaves the player-only mode before anything else.
    if (ref.read(playerOnlyModeProvider)) {
      ref.read(playerOnlyModeProvider.notifier).exit();
      return;
    }
    final navigator = _navigator;
    if (navigator != null && navigator.canPop()) {
      // maybePop, not pop: the screen on top may guard its back (the list
      // editor asks before dropping unsaved changes).
      unawaited(navigator.maybePop());
    } else if (_current != ShellTab.home) {
      setState(() {
        _current = ShellTab.home;
        _visited.add(ShellTab.home);
      });
    }
  }

  Widget _root(ShellTab tab) => switch (tab) {
    ShellTab.home => const HomeScreen(),
    ShellTab.library => const LibraryScreen(),
    ShellTab.upNext => const QueueScreen(),
    ShellTab.search => const _SearchTab(),
    ShellTab.you => const YouScreen(),
  };

  /// Shows the Library destination and, once it is there, puts the screen
  /// [build] makes on its root (replacing what was open on it); with no
  /// [build] the Library root shows every podcast in one list.
  void _openInLibrary(Widget Function()? build) {
    if (build == null) {
      ref.read(libraryPreferencesRepositoryProvider).setView(LibraryView.all);
    }
    setState(() {
      _current = ShellTab.library;
      _visited.add(ShellTab.library);
    });
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final navigator = _keys[ShellTab.library.index].currentState;
      if (!mounted || navigator == null) return;
      navigator.popUntil((route) => route.isFirst);
      if (build != null) {
        navigator.push<void>(MaterialPageRoute(builder: (_) => build()));
      }
    });
  }

  void _setCollapsed(bool collapsed) => ref
      .read(screenPreferencesRepositoryProvider)
      .setSidebarCollapsed(collapsed);

  /// The destinations' stack, in a semantics node of its own. Without it the
  /// modal barrier of a route in a destination's Navigator (a BlockSemantics)
  /// reaches the shell's route node and blocks the semantics of what is painted
  /// before the stack: the sidebar and the title bar. Their OverlayPortal
  /// anchors then drop out of the tree while the portal's overlay child
  /// (traversal child) is still sent, and Flutter 3.50.0's accessibility
  /// bridge rejects that first update ("0 will not be in the tree and is not
  /// the new root") and every update after it (flutter/flutter#193588).
  Widget _content() => Semantics(
    container: true,
    explicitChildNodes: true,
    child: _banneredStack(),
  );

  // The banner of a critical announcement sits above every tab (S3).
  Widget _banneredStack() => AnnouncementBannerFrame(
    child: Stack(
      key: _contentKey,
      fit: StackFit.expand,
      children: [
        for (final tab in _tabs)
          if (_visited.contains(tab))
            Offstage(
              offstage: tab != _current,
              child: TickerMode(
                enabled: tab == _current,
                child: ExcludeFocus(
                  excluding: tab != _current,
                  child: Navigator(
                    key: _keys[tab.index],
                    observers: [_observers[tab.index]],
                    onGenerateRoute: (_) =>
                        MaterialPageRoute<void>(builder: (_) => _root(tab)),
                  ),
                ),
              ),
            ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Keeps the last station played for the next launch (S4.8).
    ref.watch(lastStationTrackerProvider);
    final atHomeRoot =
        _current == ShellTab.home && !(_navigator?.canPop() ?? false);
    final loaded = ref.watch(
      playbackStateProvider.select((s) => s.value?.episode != null),
    );
    ref.listen(shellOpenProvider, (_, request) {
      if (request != null) _runOpen(request);
    });
    ref.listen(transcribeNeedsChoiceProvider, (_, target) {
      if (target == null) return;
      ref.read(transcribeNeedsChoiceProvider.notifier).clear();
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.transcribeNeedsChoice),
          action: SnackBarAction(
            label: l10n.transcribeEpisodeAction,
            onPressed: () => unawaited(
              showTranscriptSheet(
                context,
                podcast: target.podcast,
                episode: target.episode,
              ),
            ),
          ),
        ),
      );
    });
    ref.listen(playerOnlyModeProvider, (_, on) {
      // Entered from the full player: close it (and anything over the shell).
      if (on) {
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      }
    });
    // Nothing loaded: the mode ends (and does not come back by itself).
    ref.listen(playbackStateProvider.select((s) => s.value?.episode != null), (
      _,
      loaded,
    ) {
      if (!loaded) ref.read(playerOnlyModeProvider.notifier).exit();
    });
    final playerOnly = ref.watch(playerOnlyModeProvider) && loaded;
    // The Mac's automatic transcription queue runs for as long as it is read:
    // the shell reads it (D35, S6); elsewhere it is never created.
    if (ref.watch(
      platformServicesProvider.select((s) => s.autoTranscription),
    )) {
      ref.watch(autoTranscriptionQueueProvider);
    }
    // macOS: our own bar under the transparent native title bar (T3d).
    final topBar = ref.watch(
      platformServicesProvider.select((s) => s.unifiedTitleBar),
    );
    // The whole layout stays built (hidden) under the player-only view, so
    // each destination keeps its stack and state.
    return DesktopShortcuts(
      child: PopScope(
        canPop: atHomeRoot && !playerOnly,
        onPopInvokedWithResult: _onBack,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: playerOnly,
              child: TickerMode(
                enabled: !playerOnly,
                child: ExcludeFocus(
                  excluding: playerOnly,
                  child: topBar
                      ? Column(
                          children: [
                            ShellTopBar(
                              canGoBack: _navigator?.canPop() ?? false,
                              canGoForward: _forward[_current]!.isNotEmpty,
                              onBack: _barBack,
                              onForward: _barForward,
                              onSearch: _showSearch,
                              searchActive: _current == ShellTab.search,
                              navigator: () => _navigator,
                              onAccount: () => _select(ShellTab.you.index),
                            ),
                            // The bar is the title bar: what is under it is
                            // not in the title-bar row `TitleBarInset` gives
                            // the routes above the shell.
                            Expanded(
                              child: TitleBarScope(
                                inRow: false,
                                child: _layout(),
                              ),
                            ),
                          ],
                        )
                      : _layout(),
                ),
              ),
            ),
            if (playerOnly) const PlayerOnlyView(),
            const IvooxPreviewOnPlay(),
          ],
        ),
      ),
    );
  }

  Widget _layout() {
    final l10n = AppLocalizations.of(context);
    // The Up Next root has its own Now playing card: the mini player would
    // repeat it.
    final atUpNextRoot =
        _current == ShellTab.upNext && !(_navigator?.canPop() ?? false);
    final labels = [
      l10n.navHome,
      l10n.navLibrary,
      l10n.queueTitle,
      l10n.navSearch,
      l10n.navYou,
    ];
    const icons = shellTabIcons;
    final collapsed =
        (ref.watch(screenPreferencesProvider).value ??
                ref.read(screenPreferencesRepositoryProvider).current)
            .sidebarCollapsed;
    final loaded = ref.watch(
      playbackStateProvider.select((s) => s.value?.episode != null),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = WindowSizeClass.of(
          constraints.maxWidth,
          height: constraints.maxHeight,
        );
        if (size == WindowSizeClass.compact) {
          return Scaffold(
            body: _content(),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The navigation bar already keeps clear of the system
                // gesture area; the mini player must not add that padding
                // twice.
                if (!atUpNextRoot)
                  MediaQuery.removePadding(
                    context: context,
                    removeBottom: true,
                    child: const MiniPlayer(),
                  ),
                NavigationBar(
                  selectedIndex: _current.index,
                  onDestinationSelected: _select,
                  destinations: [
                    for (var i = 0; i < _tabs.length; i++)
                      NavigationDestination(
                        icon: Icon(icons[i].$1),
                        selectedIcon: Icon(icons[i].$2),
                        label: labels[i],
                      ),
                  ],
                ),
              ],
            ),
          );
        }
        final sidebar = size.fitsSidebar && !collapsed;
        // The Now Playing column replaces the mini player (no duplicate
        // controls) while something is loaded.
        final column = size.showsNowPlaying && loaded;
        return Scaffold(
          body: Row(
            children: [
              if (sidebar)
                ShellSidebar(
                  selected: _current,
                  labels: labels,
                  onSelect: (tab) => _select(tab.index),
                  onCollapse: () => _setCollapsed(true),
                  onOpenAll: () => _openInLibrary(null),
                  onOpenTranscripts: () =>
                      _openInLibrary(() => const GeneratedTranscriptsScreen()),
                  onOpenMyFiles: () =>
                      _openInLibrary(() => const MyFilesScreen()),
                  onOpenHistory: () =>
                      _openInLibrary(() => const HistoryScreen()),
                  onOpenFolder: (Folder folder) =>
                      _openInLibrary(() => FolderScreen(folderId: folder.id)),
                  onOpenPodcast: (Podcast podcast) =>
                      _openInLibrary(() => PodcastScreen(podcast: podcast)),
                )
              else ...[
                SafeArea(
                  right: false,
                  child: NavigationRail(
                    selectedIndex: _current.index,
                    onDestinationSelected: _select,
                    labelType: NavigationRailLabelType.all,
                    leading: size.fitsSidebar
                        ? IconButton(
                            key: const ValueKey('rail-expand'),
                            tooltip: l10n.shellSidebarExpand,
                            onPressed: () => _setCollapsed(false),
                            icon: const Icon(Icons.keyboard_double_arrow_right),
                          )
                        : null,
                    destinations: [
                      for (var i = 0; i < _tabs.length; i++)
                        NavigationRailDestination(
                          icon: Icon(icons[i].$1),
                          selectedIcon: Icon(icons[i].$2),
                          label: Text(labels[i]),
                        ),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 1),
              ],
              Expanded(
                child: Column(
                  children: [
                    Expanded(child: _content()),
                    if (!atUpNextRoot && !column) const MiniPlayer(),
                  ],
                ),
              ),
              if (column) const NowPlayingColumn(),
            ],
          ),
        );
      },
    );
  }
}

/// Tells the shell when a tab's stack changes.
class _StackObserver extends NavigatorObserver {
  _StackObserver({
    required this.onChange,
    required this.onPush,
    required this.onPop,
  });

  final VoidCallback onChange;
  final VoidCallback onPush;
  final void Function(Route<dynamic> route) onPop;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    onPush();
    onChange();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    onPop(route);
    onChange();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      onChange();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      onChange();
}

/// The Search tab: the search / paste URL / add screen as a tab root. A
/// subscribed podcast opens on top of it, inside the tab.
class _SearchTab extends ConsumerStatefulWidget {
  const _SearchTab();

  @override
  ConsumerState<_SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends ConsumerState<_SearchTab> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The Search shortcut asks for the keyboard.
    // (With the title bar's field, that one takes it, see ShellTopBar.)
    if (!ref.watch(platformServicesProvider).unifiedTitleBar) {
      ref.listen(searchFocusRequestProvider, (_, _) => _focus.requestFocus());
    }
    return AddPodcastScreen(
      searchFocus: _focus,
      onSubscribed: (Podcast podcast) => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
    );
  }
}
