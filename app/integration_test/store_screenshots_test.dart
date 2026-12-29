// Store screenshots of the real app with the fictional demo podcasts
// (tool/store-screenshots/demo). Not a test of behavior: it seeds an in-memory
// database through the app's own repositories and asks the host for the
// pictures by logging `SCREENSHOT <name>` (see run.sh).
//
//   tool/store-screenshots/run.sh <en|es|ca>
//   tool/store-screenshots/run-ios.sh <en|es|ca> <iphone|ipad>
//   tool/store-screenshots/run-macos.sh <en|es|ca>
//
// Needs the demo feeds served at SCREENSHOT_BASE (the Android emulator reaches
// the computer at 10.0.2.2, the iOS simulator at localhost) and the driver in test_driver/integration_test.dart.
import 'dart:async' show unawaited;

import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/domain/appearance_mode.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/state/first_run.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/whats_new.dart';
import 'package:blackholecast/ui/home/home_screen.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/player/transcript_sheet.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/shell/app_shell.dart' show ShellTab;
import 'package:blackholecast/ui/shell/now_playing_column.dart';
import 'package:blackholecast/ui/stats/stats_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

const _locale = String.fromEnvironment('SCREENSHOT_LOCALE', defaultValue: 'en');
const _base = String.fromEnvironment(
  'SCREENSHOT_BASE',
  defaultValue: 'http://10.0.2.2:8765',
);

const _slugs = [
  'frecuencias',
  'small-signals',
  'hedgerow-hours',
  'trac-i-mida',
  'tinta-y-ceniza',
];

/// Per language: the podcast that plays (player and transcript in the UI
/// language), the one whose page is shown, and the texts of the seeded user
/// data (folders, lists, notes), which are the user's own words.
class _Plan {
  const _Plan({
    required this.playing,
    required this.detail,
    required this.folders,
    required this.lists,
    required this.notes,
  });

  final String playing;
  final String detail;
  final (String, String) folders;
  final (String, String) lists;
  final List<String> notes;
}

const _plans = {
  'en': _Plan(
    playing: 'small-signals',
    detail: 'hedgerow-hours',
    folders: ('Learning', 'Slow listening'),
    lists: ('Quick listens', 'Long walks'),
    notes: [
      'Great explanation of the tide effect, share with Sam',
      'Look up the original paper',
      'The wren story, for the kids',
      'Send this one to a friend',
    ],
  ),
  'es': _Plan(
    playing: 'frecuencias',
    detail: 'tinta-y-ceniza',
    folders: ('Aprender', 'Escucha lenta'),
    lists: ('Ratos cortos', 'Paseos largos'),
    notes: [
      'El zumbido nocturno, ideal para la próxima grabación',
      'Buscar la fuente original',
      'La historia del chochín, para los niños',
      'Compartir este con una amiga',
    ],
  ),
  'ca': _Plan(
    playing: 'trac-i-mida',
    detail: 'frecuencias',
    folders: ('Aprendre', 'Escolta lenta'),
    lists: ('Moments curts', 'Passejos llargs'),
    notes: [
      "Aquest groc de l'andana, per al proper projecte",
      'Buscar la font original',
      'La història del reietó, per als nens',
      'Passar aquest a una amiga',
    ],
  ),
};

/// Episodes queued in Up Next, as (podcast, episode number in the feed).
const _queue = [
  ('tinta-y-ceniza', 1),
  ('hedgerow-hours', 1),
  ('small-signals', 2),
  ('trac-i-mida', 1),
  ('frecuencias', 2),
];

/// The directory behind Discover (trending, new shows, categories): our own
/// fictional shows, whose covers are served next to the demo feeds. They have
/// no feed: nothing opens them in the pictures.
class _DemoDirectory implements DiscoverApi {
  _DemoDirectory(this._base);

  final String _base;

  static const _science = DiscoverCategory(67, 'Science');
  static const _society = DiscoverCategory(77, 'Society & Culture');
  static const _history = DiscoverCategory(28, 'History');
  static const _leisure = DiscoverCategory(42, 'Leisure');
  static const _fiction = DiscoverCategory(26, 'Fiction');
  static const _health = DiscoverCategory(29, 'Health & Fitness');

  // (slug, title, author, language, category), most trending first.
  static const _shows = [
    ('lanternfish-weekly', 'Lanternfish Weekly', 'Maya Okafor', 'en', _science),
    ('cuaderno-de-arena', 'Cuaderno de Arena', 'Irene Solís', 'es', _history),
    ('taula-llarga', 'Taula Llarga', 'Pau Ferrer', 'ca', _leisure),
    ('the-quiet-orchard', 'The Quiet Orchard', 'Tom Hale', 'en', _leisure),
    ('voces-del-tranvia', 'Voces del Tranvía', 'Marta Ibáñez', 'es', _society),
    ('veus-de-la-serra', 'Veus de la Serra', 'Jordi Vidal', 'ca', _society),
    ('pocket-atlas', 'Pocket Atlas', 'Lena Brandt', 'en', _history),
    ('mothlight', 'Mothlight', 'Ada Whitfield', 'en', _fiction),
    ('la-hora-lenta', 'La Hora Lenta', 'Carmen Roda', 'es', _health),
  ];

  List<DiscoverPodcast> _podcasts(Iterable<int> order, {int? category}) => [
    for (final i in order)
      if (category == null || _shows[i].$5.id == category)
        DiscoverPodcast(
          feedUrl: Uri.parse('$_base/feeds/${_shows[i].$1}.xml'),
          title: _shows[i].$2,
          author: _shows[i].$3,
          imageUrl: Uri.parse('$_base/covers/${_shows[i].$1}.png'),
          language: _shows[i].$4,
          categories: [_shows[i].$5],
          podcastGuid: 'demo-${_shows[i].$1}',
          trendScore: 100.0 - i,
        ),
  ];

  @override
  Future<List<DiscoverPodcast>> trending({
    required List<String> languages,
    int? category,
    int max = 30,
  }) async =>
      _podcasts(List.generate(_shows.length, (i) => i), category: category);

  @override
  Future<List<DiscoverPodcast>> newShows({
    required List<String> languages,
    int max = 30,
  }) async =>
      _podcasts(List.generate(_shows.length, (i) => _shows.length - 1 - i));

  @override
  Future<List<DiscoverCategory>> categories() async => [
    _science,
    _society,
    _history,
    _leisure,
    _fiction,
    _health,
  ];

  @override
  Future<List<DiscoverPodcast>> homeSuggestions({
    String? language,
    int max = 8,
  }) async => const [];

  @override
  Future<DiscoverPodcast?> byGuid(String guid) async => null;

  @override
  Future<List<DiscoverPodcast>> byPerson(String name) async => const [];
}

Uri _feed(String slug) => Uri.parse('$_base/feeds/$slug.xml');

/// Episode [n] (1 = newest) of [podcast].
Episode _episode(Podcast podcast, int n) =>
    podcast.episodes.firstWhere((e) => e.guid.endsWith('-$n'));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The iOS simulator only runs debug builds: no "DEBUG" ribbon in the pictures.
  WidgetsApp.debugAllowBannerOverride = false;
  final plan = _plans[_locale] ?? (throw StateError('Unknown $_locale'));

  testWidgets('store screenshots ($_locale)', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        ...await bootstrapAudio(database: db),
        discoverApiProvider.overrideWithValue(_DemoDirectory(_base)),
      ],
    );
    addTearDown(container.dispose);

    /// Lets the frames and the network run for [ms] without waiting for the
    /// ring animation, which never settles while an episode plays.
    Future<void> settle([int ms = 800]) async {
      final end = DateTime.now().add(Duration(milliseconds: ms));
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    // --- Seed through the app's own repositories ---------------------------
    final podcasts = <String, Podcast>{};
    for (final slug in _slugs) {
      podcasts[slug] = await container
          .read(podcastRepositoryProvider)
          .subscribe(_feed(slug));
    }
    Podcast pod(String slug) => podcasts[slug]!;

    await container.read(appearanceRepositoryProvider).set(AppearanceMode.dark);
    // The seeded library already has subscriptions, so the welcome would not
    // show; say it anyway, so the pictures never depend on that rule.
    await container.read(welcomeRepositoryProvider).markSeen();
    // Same for the what's-new sheet of this build.
    await container
        .read(whatsNewRepositoryProvider)
        .record(container.read(appBuildProvider));

    final folders = container.read(folderRepositoryProvider);
    final learning = await folders.create(
      name: plan.folders.$1,
      colour: SmartListColour.sky,
      icon: FolderIcon.learn,
    );
    final slow = await folders.create(
      name: plan.folders.$2,
      colour: SmartListColour.sage,
      icon: FolderIcon.heart,
    );
    for (final s in ['small-signals', 'tinta-y-ceniza']) {
      await folders.setFolder(pod(s).feedUrl, learning.id);
    }
    for (final s in ['frecuencias', 'hedgerow-hours']) {
      await folders.setFolder(pod(s).feedUrl, slow.id);
    }

    final lists = container.read(smartListRepositoryProvider);
    await lists.create(
      name: plan.lists.$1,
      colour: SmartListColour.sand,
      definition: const SmartListDefinition(maxMinutes: 30),
    );
    await lists.create(
      name: plan.lists.$2,
      colour: SmartListColour.violet,
      definition: const SmartListDefinition(minMinutes: 35),
    );

    final states = container.read(episodeStateRepositoryProvider);
    // Older episodes already heard.
    for (final (slug, n) in [
      ('frecuencias', 4),
      ('frecuencias', 3),
      ('small-signals', 4),
      ('tinta-y-ceniza', 4),
      ('tinta-y-ceniza', 3),
      ('hedgerow-hours', 4),
      ('trac-i-mida', 4),
    ]) {
      await states.markPlayed(pod(slug).feedUrl, _episode(pod(slug), n).guid);
    }
    // Started, shown in "Continue listening".
    await states.savePosition(
      pod('hedgerow-hours').feedUrl,
      _episode(pod('hedgerow-hours'), 2).guid,
      const Duration(minutes: 6, seconds: 40),
    );
    await states.savePosition(
      pod('tinta-y-ceniza').feedUrl,
      _episode(pod('tinta-y-ceniza'), 2).guid,
      const Duration(minutes: 21, seconds: 5),
    );

    final history = container.read(historyRepositoryProvider);
    for (final (slug, n) in [
      ('tinta-y-ceniza', 3),
      ('frecuencias', 3),
      ('small-signals', 4),
      ('hedgerow-hours', 4),
      ('trac-i-mida', 4),
      ('tinta-y-ceniza', 4),
    ]) {
      await history.record(pod(slug), _episode(pod(slug), n));
    }

    final playing = pod(plan.playing);
    final featured = _episode(playing, 1);
    final bookmarks = container.read(bookmarkRepositoryProvider);
    await bookmarks.add(
      feedUrl: playing.feedUrl.toString(),
      guid: featured.guid,
      positionMs: 14000,
      note: plan.notes[0],
    );
    // Three more bookmarks on other podcasts, as (podcast, episode, ms).
    final others = [
      ('tinta-y-ceniza', 2, 1085000),
      ('hedgerow-hours', 1, 260000),
      (
        _slugs.firstWhere(
          (s) =>
              !{plan.playing, 'hedgerow-hours', 'tinta-y-ceniza'}.contains(s),
        ),
        3,
        570000,
      ),
    ];
    for (final (i, (slug, n, ms)) in others.indexed) {
      await bookmarks.add(
        feedUrl: pod(slug).feedUrl.toString(),
        guid: _episode(pod(slug), n).guid,
        positionMs: ms,
        note: plan.notes[i + 1],
      );
    }

    final stats = container.read(listeningStatsRepositoryProvider);
    final today = DateTime.now();
    const minutesPerDay = [48, 22, 65, 35, 80, 41, 58];
    final increments = <StatsIncrement>[];
    for (var back = 0; back < 28; back++) {
      final day = statsDay(DateTime(today.year, today.month, today.day - back));
      final base = minutesPerDay[back % 7];
      for (final (i, slug) in _slugs.indexed) {
        final minutes = (base * (5 - i) / 9).round();
        if (minutes <= 0 || (back + i) % 3 == 2) continue;
        increments.add(
          StatsIncrement(
            day: day,
            feedUrl: pod(slug).feedUrl,
            listened: Duration(minutes: minutes),
            speedSaved: Duration(minutes: (minutes * 0.18).round()),
            skipSaved: Duration(minutes: (minutes * 0.05).round()),
            trimSaved: Duration(seconds: minutes * 6),
          ),
        );
      }
    }
    await stats.add(increments);

    final queue = container.read(queueRepositoryProvider);
    var queued = 0;
    for (final (slug, n) in _queue) {
      if (slug == plan.playing && n == 1) continue;
      if (queued == 4) break;
      await queue.addLast(pod(slug), _episode(pod(slug), n));
      queued++;
    }

    // --- Start the app ------------------------------------------------------
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: BlackholeCastApp(locale: Locale(_locale)),
      ),
    );
    await settle(2500);
    await settle();

    Future<void> shot(String name) async {
      await settle(1200);
      // tool/store-screenshots/run.sh watches the log for this line and takes
      // the real screen (status bar included) with adb while the screen stays
      // still.
      debugPrint('SCREENSHOT $name');
      await settle(3500);
    }

    // The bottom bar on phones, the sidebar on tablets.
    Future<void> tab(int index) async {
      final bar = find.byType(NavigationDestination);
      final target = bar.evaluate().isNotEmpty
          ? bar.at(index)
          : find.byKey(ValueKey('sidebar-nav-${ShellTab.values[index].name}'));
      await tester.tap(target);
      await settle(1500);
    }

    // Plays the featured episode, jumps to the second chapter and lets it run.
    final player = container.read(episodePlayerProvider);
    await player.play(playing, featured);
    for (var i = 0; i < 100 && player.state.duration == null; i++) {
      await settle(200);
    }
    expect(player.state.error, isNull);
    await player.seek(const Duration(seconds: 13));
    await settle(1000);

    // 01 Player, playing. Wide windows (the Mac) show the Now Playing column
    // instead of the mini player: open the player the way the column does.
    final mini = find.byType(MiniPlayer);
    if (mini.evaluate().isNotEmpty) {
      await tester.tap(mini);
    } else {
      unawaited(
        Navigator.of(
          tester.element(find.byType(NowPlayingColumn)),
        ).push<void>(MaterialPageRoute(builder: (_) => const PlayerScreen())),
      );
    }
    await settle(1500);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await shot('01-player');

    // 02 Transcript with the current line highlighted: freeze the position.
    await player.pause();
    await settle(500);
    unawaited(showTranscriptSheet(tester.element(find.byType(PlayerScreen))));
    await settle(2000);
    await shot('02-transcript');
    // Close the transcript sheet and then the player (both are routes; the
    // player has no back button, it closes with its down chevron or a swipe).
    Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
    await settle(1000);
    Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
    await settle(1500);
    expect(find.byType(PlayerScreen), findsNothing);

    // 03 Home.
    await tab(0);
    expect(find.byType(HomeScreen), findsOneWidget);
    await shot('03-home');

    // 04 Discover (the Search tab before typing): explore first, then trending.
    await tab(3);
    await settle(2500);
    // The search field takes the focus on opening: no keyboard, no caret.
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(1500);
    await shot('04-discover');

    // 05 Library with folders.
    await tab(1);
    await shot('05-library');

    // 06 A podcast page.
    final shell = find.byType(NavigationBar).evaluate().isNotEmpty
        ? find.byType(NavigationBar)
        : find.byKey(const ValueKey('sidebar'));
    final navigator = Navigator.of(tester.element(shell));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => PodcastScreen(podcast: pod(plan.detail)),
        ),
      ),
    );
    await settle(2000);
    expect(find.byType(PodcastScreen), findsOneWidget);
    // Scroll a little: the cover and the episode list both show.
    await tester.dragFrom(
      tester.getCenter(find.byType(PodcastScreen)),
      const Offset(0, -120),
    );
    await settle(500);
    await shot('06-podcast');
    navigator.pop();
    await settle(800);

    // 07 Up Next.
    await tab(2);
    await shot('07-up-next');

    // 08 Statistics (the screen of a Home activity tile).
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => const StatsScreen()),
      ),
    );
    await settle(2500);
    // The month: a week that has just started has hardly any bars.
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data == 'Month' || w.data == 'Mes'),
      ),
    );
    await settle(1500);
    await shot('08-stats');
    debugPrint('store screenshots done');
  });
}
