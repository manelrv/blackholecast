import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/shortcuts.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/home/new_episodes.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/queue/queue_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_shortcut_platform.dart';
import '../support/pump_app.dart';

const _pause = Duration(milliseconds: 600);

final alpha = podcastOf(
  'Alpha',
  episodes: [
    episodeOf('one', duration: const Duration(minutes: 30)),
    episodeOf('two', duration: const Duration(minutes: 30)),
  ],
);
final beta = podcastOf(
  'Beta',
  episodes: [episodeOf('uno', duration: const Duration(minutes: 30))],
);

const started = EpisodeState(position: Duration(minutes: 1));

Future<(FakeShortcutPlatform, FakeEpisodePlayer)> open(
  WidgetTester tester, {
  FakeShortcutPlatform? platform,
  FakeIntentsShortcutSource? intents,
  FakeEpisodeStateRepository? states,
  String locale = 'en',
  ShellTab tab = ShellTab.home,
}) async {
  final fake = platform ?? FakeShortcutPlatform();
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha, beta]),
    player: player,
    episodeStates: states,
    locale: locale,
    tab: tab,
    overrides: [
      shortcutPlatformProvider.overrideWithValue(fake),
      if (intents != null)
        intentsShortcutSourceProvider.overrideWithValue(intents),
    ],
  );
  return (fake, player);
}

FakeEpisodeStateRepository startedStates() => FakeEpisodeStateRepository()
  ..seed(alpha.feedUrl, 'two', started)
  ..seed(beta.feedUrl, 'uno', started);

int selectedTab(WidgetTester tester) =>
    tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

void main() {
  group('dispatcher', () {
    test('ids are stable', () {
      expect(
        [for (final a in ShortcutAction.values) a.id],
        [
          // The ids of the quick actions and App Intents never change.
          'resume',
          'up_next',
          'new_episodes',
          'search',
          // Desktop menu bar.
          'home',
          'library',
          'you',
          'settings',
          'import_opml',
          'export_opml',
          // Widgets (iOS): tap on a home-screen widget.
          'player',
        ],
      );
      expect(ShortcutAction.fromId('up_next'), ShortcutAction.upNext);
      expect(ShortcutAction.fromId('nope'), isNull);
      expect(ShortcutAction.fromId(null), isNull);
    });

    test('queues until attached, then runs each action once, in order', () {
      final dispatcher = ShortcutDispatcher()
        ..dispatch(ShortcutAction.search)
        ..dispatch(ShortcutAction.upNext);
      expect(dispatcher.pending, [
        ShortcutAction.search,
        ShortcutAction.upNext,
      ]);
      final ran = <ShortcutAction>[];
      dispatcher.attach(ran.add);
      expect(ran, [ShortcutAction.search, ShortcutAction.upNext]);
      expect(dispatcher.pending, isEmpty);
      dispatcher.dispatch(ShortcutAction.resume);
      expect(ran.last, ShortcutAction.resume);
      expect(ran, hasLength(3));
      // A second shell later does not replay anything.
      final again = <ShortcutAction>[];
      dispatcher
        ..detach(ran.add)
        ..attach(again.add);
      expect(again, isEmpty);
    });

    test('after detach, actions queue again', () {
      final dispatcher = ShortcutDispatcher();
      final ran = <ShortcutAction>[];
      dispatcher
        ..attach(ran.add)
        ..detach(ran.add)
        ..dispatch(ShortcutAction.search);
      expect(ran, isEmpty);
      expect(dispatcher.pending, [ShortcutAction.search]);
    });
  });

  group('actions', () {
    testWidgets('resume plays the first Continue listening item and opens '
        'the player', (tester) async {
      final (platform, player) = await open(
        tester,
        states: startedStates(),
        tab: ShellTab.library,
      );
      platform.tap(ShortcutAction.resume);
      await tester.pumpAndSettle();
      expect(player.playCalls, hasLength(1));
      expect(player.playCalls.single.$1.title, 'Beta');
      expect(player.playCalls.single.$2.guid, 'uno');
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('resume with nothing started opens Home and plays nothing', (
      tester,
    ) async {
      final (platform, player) = await open(tester, tab: ShellTab.library);
      platform.tap(ShortcutAction.resume);
      await tester.pumpAndSettle();
      expect(player.playCalls, isEmpty);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(selectedTab(tester), ShellTab.home.index);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
    });

    testWidgets('player opens the player and changes nothing in playback', (
      tester,
    ) async {
      final (platform, player) = await open(
        tester,
        states: startedStates(),
        tab: ShellTab.library,
      );
      platform.tap(ShortcutAction.player);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(player.playCalls, isEmpty);
      expect(player.pauseCalls, 0);
      expect(player.resumeCalls, 0);
    });

    testWidgets('up next opens the Up Next tab at its root', (tester) async {
      final (platform, _) = await open(tester);
      platform.tap(ShortcutAction.upNext);
      await tester.pumpAndSettle();
      expect(selectedTab(tester), ShellTab.upNext.index);
      expect(find.byType(QueueScreen), findsOneWidget);
    });

    testWidgets('new episodes opens the full list on Home', (tester) async {
      final (platform, _) = await open(tester, tab: ShellTab.you);
      platform.tap(ShortcutAction.newEpisodes);
      await tester.pumpAndSettle();
      expect(selectedTab(tester), ShellTab.home.index);
      expect(find.byType(NewEpisodesScreen), findsOneWidget);
      // Once: the same shortcut again does not stack a second list.
      platform.tap(ShortcutAction.newEpisodes);
      await tester.pumpAndSettle();
      expect(find.byType(NewEpisodesScreen), findsOneWidget);
    });

    testWidgets('search opens Search with the field focused', (tester) async {
      final (platform, _) = await open(tester);
      platform.tap(ShortcutAction.search);
      await tester.pumpAndSettle();
      expect(selectedTab(tester), ShellTab.search.index);
      final field = find.descendant(
        of: find.byKey(const ValueKey('search-field')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    });

    testWidgets('search focuses the field again when the tab was visited', (
      tester,
    ) async {
      final (platform, _) = await open(tester, tab: ShellTab.search);
      await openTab(tester, ShellTab.library);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      platform.tap(ShortcutAction.search);
      await tester.pumpAndSettle();
      expect(selectedTab(tester), ShellTab.search.index);
      final field = find.descendant(
        of: find.byKey(const ValueKey('search-field')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    });

    testWidgets('a shortcut closes the player over the shell', (tester) async {
      final (platform, _) = await open(tester, states: startedStates());
      platform.tap(ShortcutAction.resume);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      platform.tap(ShortcutAction.upNext);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.byType(QueueScreen), findsOneWidget);
    });
  });

  group('cold start', () {
    testWidgets('the launching shortcut runs once the shell is built', (
      tester,
    ) async {
      final (_, player) = await open(
        tester,
        platform: FakeShortcutPlatform(launchAction: ShortcutAction.resume),
        states: startedStates(),
      );
      expect(player.playCalls, hasLength(1));
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('the launching shortcut opens its tab', (tester) async {
      await open(
        tester,
        platform: FakeShortcutPlatform(launchAction: ShortcutAction.upNext),
      );
      expect(selectedTab(tester), ShellTab.upNext.index);
      expect(find.byType(QueueScreen), findsOneWidget);
    });
  });

  group('Siri and Shortcuts (App Intents)', () {
    testWidgets('an intent that ran before the shell runs once it is built', (
      tester,
    ) async {
      final (_, player) = await open(
        tester,
        intents: FakeIntentsShortcutSource(launchAction: ShortcutAction.resume),
        states: startedStates(),
      );
      expect(player.playCalls, hasLength(1));
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('an intent while the app runs opens its tab', (tester) async {
      final intents = FakeIntentsShortcutSource();
      await open(tester, intents: intents);
      intents.run(ShortcutAction.upNext);
      await tester.pump(_pause);
      expect(selectedTab(tester), ShellTab.upNext.index);
    });
  });

  group('registered shortcuts', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final es = lookupAppLocalizations(const Locale('es'));
    final ca = lookupAppLocalizations(const Locale('ca'));

    testWidgets('nothing started: three, in order, Resume omitted', (
      tester,
    ) async {
      final (platform, _) = await open(tester);
      await tester.pump(_pause);
      expect(platform.lists, hasLength(1));
      expect(platform.current.map((e) => e.action), [
        ShortcutAction.upNext,
        ShortcutAction.newEpisodes,
        ShortcutAction.search,
      ]);
      expect(platform.titles, ['Up Next', 'New episodes', 'Search']);
      expect(platform.titles, [
        en.shortcutUpNext,
        en.shortcutNewEpisodes,
        en.shortcutSearch,
      ]);
    });

    testWidgets('started: four, Resume first and named after the podcast', (
      tester,
    ) async {
      final (platform, _) = await open(tester, states: startedStates());
      await tester.pump(_pause);
      expect(platform.current.map((e) => e.action), [
        ShortcutAction.resume,
        ShortcutAction.upNext,
        ShortcutAction.newEpisodes,
        ShortcutAction.search,
      ]);
      expect(platform.titles, [
        'Resume: Beta',
        'Up Next',
        'New episodes',
        'Search',
      ]);
    });

    testWidgets('titles in Spanish', (tester) async {
      final (platform, _) = await open(
        tester,
        states: startedStates(),
        locale: 'es',
      );
      await tester.pump(_pause);
      expect(platform.titles, [
        'Seguir: Beta',
        es.shortcutUpNext,
        'Nuevos episodios',
        'Buscar',
      ]);
    });

    testWidgets('titles in Catalan', (tester) async {
      final (platform, _) = await open(
        tester,
        states: startedStates(),
        locale: 'ca',
      );
      await tester.pump(_pause);
      expect(platform.titles, [
        'Continua: Beta',
        ca.shortcutUpNext,
        'Episodis nous',
        'Cerca',
      ]);
    });

    testWidgets('a long podcast name is shortened', (tester) async {
      final long = podcastOf(
        'A podcast with a very long name indeed',
        episodes: [episodeOf('e')],
      );
      final states = FakeEpisodeStateRepository()
        ..seed(long.feedUrl, 'e', started);
      final platform = FakeShortcutPlatform();
      await pumpApp(
        tester,
        FakePodcastRepository([long]),
        episodeStates: states,
        tab: ShellTab.home,
        overrides: [shortcutPlatformProvider.overrideWithValue(platform)],
      );
      await tester.pump(_pause);
      expect(platform.titles.first, 'Resume: A podcast with a…');
      expect(platform.titles.first.length, lessThanOrEqualTo(26));
    });

    testWidgets('the Resume title follows the first Continue item and '
        'is set again only on change', (tester) async {
      final states = FakeEpisodeStateRepository();
      final (platform, _) = await open(tester, states: states);
      await tester.pump(_pause);
      expect(platform.lists, hasLength(1));

      states.seed(alpha.feedUrl, 'one', started);
      await tester.pump();
      await tester.pump();
      await tester.pump(_pause);
      expect(platform.lists, hasLength(2));
      expect(platform.titles.first, 'Resume: Alpha');

      // A newer episode of another podcast moves to the front.
      states.seed(beta.feedUrl, 'uno', started);
      await tester.pump();
      await tester.pump();
      await tester.pump(_pause);
      expect(platform.lists, hasLength(3));
      expect(platform.titles.first, 'Resume: Beta');

      // The same podcast, another position: nothing to set.
      states.seed(
        beta.feedUrl,
        'uno',
        const EpisodeState(position: Duration(minutes: 2)),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(_pause);
      expect(platform.lists, hasLength(3));
    });
  });
}
