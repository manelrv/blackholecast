import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../domain/shortcuts.dart';
import '../../state/providers.dart';
import '../add_podcast/add_podcast_screen.dart';
import '../home/home_screen.dart';
import '../home/new_episodes.dart';
import '../library/library_screen.dart';
import '../player/mini_player.dart';
import '../player/player_screen.dart';
import '../podcast/podcast_screen.dart';
import '../queue/queue_screen.dart';
import '../you/you_screen.dart';

/// The tabs of the navigation shell, in bar order.
enum ShellTab { home, library, upNext, search, you }

/// The navigation shell (S4): a bar of five tabs, each with its own
/// [Navigator] (so a tab keeps its pushed screens while another is shown),
/// and the mini player above the bar on every tab (but the Up Next root, whose
/// Now playing card says the same).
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
  late final _observers = [
    for (final _ in _tabs) _StackObserver(_stackChanged),
  ];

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
      case ShortcutAction.search:
        _goTo(ShellTab.search);
        // After the frame that shows the tab (a hidden tab takes no focus).
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted) ref.read(searchFocusRequestProvider.notifier).request();
        });
    }
  }

  /// Shows [tab] at its root, with nothing over the shell.
  void _goTo(ShellTab tab) {
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final atHomeRoot =
        _current == ShellTab.home && !(_navigator?.canPop() ?? false);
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
    const icons = [
      (Icons.home_outlined, Icons.home),
      (Icons.library_music_outlined, Icons.library_music),
      (Icons.queue_music_outlined, Icons.queue_music),
      (Icons.search, Icons.search),
      (Icons.person_outline, Icons.person),
    ];
    return PopScope(
      canPop: atHomeRoot,
      onPopInvokedWithResult: _onBack,
      child: Scaffold(
        body: Stack(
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
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The navigation bar already keeps clear of the system gesture
            // area; the mini player must not add that padding twice.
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
      ),
    );
  }
}

/// Tells the shell when a tab's stack changes.
class _StackObserver extends NavigatorObserver {
  _StackObserver(this.onChange);

  final VoidCallback onChange;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      onChange();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      onChange();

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
    ref.listen(searchFocusRequestProvider, (_, _) => _focus.requestFocus());
    return AddPodcastScreen(
      searchFocus: _focus,
      onSubscribed: (Podcast podcast) => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
    );
  }
}
