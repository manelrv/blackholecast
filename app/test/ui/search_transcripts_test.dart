import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/search_service.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';

import 'dart:async';

import 'package:blackholecast/ui/search/unified_search_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_desktop_window.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_recent_searches_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/fake_search_service.dart';
import '../support/pump_app.dart';

/// T1 of `odd/tasks/transcripts.md` (S3, S7): the "In transcripts" group on
/// the Search screen and in the desktop panel, and what a hit opens.
final l10n = lookupAppLocalizations(const Locale('en'));
const debounce = Duration(milliseconds: 400);
final field = find.byKey(const ValueKey('search-field'));

final alpha = podcastOf(
  'Alpha',
  episodes: [for (var i = 1; i <= 7; i++) episodeOf('Alpha story $i')],
);

TranscriptHit hitOf(
  int i, {
  Duration? start = const Duration(minutes: 12, seconds: 34),
}) => TranscriptHit(
  podcast: alpha,
  episode: alpha.episodes[i - 1],
  snippet: '…hablamos del volcán en la línea $i…',
  start: start,
);

FakeSearchService serviceOf({List<TranscriptHit>? hits}) => FakeSearchService(
  directory: FakeSearchRepository([resultOf('Zeta')]),
  podcasts: [alpha],
  episodes: [episodeHitOf(alpha, alpha.episodes[0])],
  transcripts: hits ?? [hitOf(1), hitOf(2)],
);

Finder groupLabel(String name) => find.byKey(ValueKey('search-group-$name'));
Finder hitRow(int i) => find.byKey(
  ValueKey('search-transcript-${alpha.feedUrl}-${alpha.episodes[i - 1].guid}'),
);

Future<({FakeEpisodePlayer player, FakeEpisodeStateRepository states})> open(
  WidgetTester tester,
  FakeSearchService service,
) async {
  final player = FakeEpisodePlayer();
  final states = FakeEpisodeStateRepository();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha]),
    tab: ShellTab.search,
    player: player,
    episodeStates: states,
    recentSearches: FakeRecentSearchesRepository(),
    searchService: service,
  );
  return (player: player, states: states);
}

Future<void> typeAndSearch(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump(debounce);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the group shows after Episodes (Discover and bookmarks come '
      'before), with the line and its time', (tester) async {
    await open(tester, serviceOf());
    await typeAndSearch(tester, 'volcan');

    expect(groupLabel('transcripts'), findsOneWidget);
    expect(find.text(l10n.searchGroupTranscripts), findsWidgets);
    double top(String g) => tester.getTopLeft(groupLabel(g)).dy;
    expect(top('episodes'), lessThan(top('transcripts')));
    expect(top('discover'), lessThan(top('episodes')));
    expect(find.text('…hablamos del volcán en la línea 1…'), findsOneWidget);
    expect(find.textContaining('Alpha · At 12:34'), findsNWidgets(2));
    expect(
      find.byTooltip(l10n.searchTranscriptPlayFrom('12:34')),
      findsNWidgets(2),
    );
  });

  testWidgets('the other groups show while the transcripts are still being '
      'searched; the group arrives after them', (tester) async {
    final gate = Completer<void>();
    final service = serviceOf()..transcriptsGate = gate.future;
    await open(tester, service);
    await tester.enterText(field, 'volcan');
    await tester.pump(debounce);
    await tester.pump();
    expect(groupLabel('podcasts'), findsOneWidget);
    expect(groupLabel('episodes'), findsOneWidget);
    expect(groupLabel('transcripts'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(groupLabel('transcripts'), findsOneWidget);
    expect(hitRow(1), findsOneWidget);
  });

  test('the controller keeps the transcripts of the same query while a new '
      'search of it is pending, and drops them for another query', () async {
    final service = serviceOf();
    final controller = UnifiedSearchController(service, limitPerGroup: 5);
    addTearDown(controller.dispose);
    controller.submit('volcan');
    await pumpEventQueue();
    expect(controller.results!.transcripts.items, hasLength(2));

    final gate = Completer<void>();
    service.transcriptsGate = gate.future;
    controller.submit('volcan');
    await pumpEventQueue();
    expect(controller.results!.transcriptsPending, isTrue);
    expect(controller.results!.transcripts.items, hasLength(2));
    gate.complete();
    await pumpEventQueue();
    expect(controller.results!.transcriptsPending, isFalse);
    expect(controller.results!.transcripts.items, hasLength(2));

    final other = Completer<void>();
    service.transcriptsGate = other.future;
    controller.submit('otro');
    await pumpEventQueue();
    expect(controller.results!.transcriptsPending, isTrue);
    expect(controller.results!.transcripts.items, isEmpty);
    other.complete();
    await pumpEventQueue();
  });

  testWidgets('an episode in both groups shows in both', (tester) async {
    await open(tester, serviceOf());
    await typeAndSearch(tester, 'volcan');
    expect(
      find.byKey(
        ValueKey('search-episode-${alpha.feedUrl}-${alpha.episodes[0].guid}'),
      ),
      findsOneWidget,
    );
    expect(hitRow(1), findsOneWidget);
  });

  testWidgets(
    'a long press and a right-click on a transcript hit open the episode '
    'actions',
    (tester) async {
      await open(tester, serviceOf());
      await typeAndSearch(tester, 'volcan');
      for (final secondary in [false, true]) {
        if (secondary) {
          await tester.tap(hitRow(2), buttons: kSecondaryButton);
        } else {
          await tester.longPress(hitRow(2));
        }
        await tester.pumpAndSettle();
        for (final label in [
          l10n.episodeDownload,
          l10n.episodeMenuMarkPlayed,
          l10n.episodeMenuPlayNext,
        ]) {
          expect(find.text(label), findsOneWidget, reason: '$secondary $label');
        }
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
      }
      expect(find.byType(EpisodeDetailScreen), findsNothing);
    },
  );

  testWidgets('a hit with a time plays the episode from that line', (
    tester,
  ) async {
    final opened = await open(tester, serviceOf());
    await typeAndSearch(tester, 'volcan');
    await tester.tap(hitRow(2));
    await tester.pumpAndSettle();
    expect(opened.player.playCalls.single.$2.guid, 'Alpha story 2');
    expect(opened.states.savePositionCalls.single, (
      alpha.feedUrl,
      'Alpha story 2',
      const Duration(minutes: 12, seconds: 34),
    ));
    expect(find.byType(EpisodeDetailScreen), findsNothing);
  });

  testWidgets('a hit on the episode that is loaded seeks, without restarting', (
    tester,
  ) async {
    final opened = await open(tester, serviceOf());
    opened.player.emit(
      PlaybackState(podcast: alpha, episode: alpha.episodes[0], playing: true),
    );
    await tester.pump();
    await typeAndSearch(tester, 'volcan');
    await tester.tap(hitRow(1));
    await tester.pumpAndSettle();
    expect(opened.player.seekCalls, [const Duration(minutes: 12, seconds: 34)]);
    expect(opened.player.playCalls, isEmpty);
  });

  testWidgets('a hit without a time opens the episode, nothing plays and no '
      'play chip shows', (tester) async {
    final opened = await open(tester, serviceOf(hits: [hitOf(1, start: null)]));
    await typeAndSearch(tester, 'volcan');
    expect(find.byKey(const ValueKey('search-transcript-play')), findsNothing);
    await tester.tap(hitRow(1));
    await tester.pumpAndSettle();
    expect(find.byType(EpisodeDetailScreen), findsOneWidget);
    expect(opened.player.playCalls, isEmpty);
  });

  group('filters', () {
    testWidgets('Episodes shows the group in full; Podcasts and Radio '
        'hide it; See all expands it under All', (tester) async {
      final service = serviceOf(hits: [for (var i = 1; i <= 7; i++) hitOf(i)]);
      await open(tester, service);
      await typeAndSearch(tester, 'volcan');
      expect(hitRow(5), findsOneWidget);
      expect(hitRow(6), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('search-see-all-transcripts')),
      );
      await tester.pumpAndSettle();
      expect(hitRow(7), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('search-filter-podcasts')));
      await tester.pumpAndSettle();
      expect(groupLabel('transcripts'), findsNothing);
      final radio = find.byKey(const ValueKey('search-filter-radio'));
      await tester.ensureVisible(radio);
      await tester.tap(radio);
      await tester.pumpAndSettle();
      expect(groupLabel('transcripts'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-filter-episodes')));
      await tester.pumpAndSettle();
      expect(groupLabel('transcripts'), findsOneWidget);
      expect(groupLabel('episodes'), findsOneWidget);
      expect(hitRow(7), findsOneWidget);
    });
  });

  group('desktop panel', () {
    const withBar = PlatformServices(
      nativeAudioEngine: false,
      androidEffects: false,
      backgroundRefresh: false,
      quickActions: false,
      appIntents: false,
      windowControls: false,
      homeWidget: false,
      desktopWindow: true,
      menuBar: false,
      unifiedTitleBar: true,
      onDeviceTranscription: false,
    );
    final barField = find.byKey(const ValueKey('top-bar-search'));

    Future<FakeEpisodePlayer> pumpPanel(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1300, 900);
      addTearDown(tester.view.reset);
      final player = FakeEpisodePlayer();
      await pumpApp(
        tester,
        FakePodcastRepository([alpha]),
        player: player,
        recentSearches: FakeRecentSearchesRepository(),
        searchService: serviceOf(),
        overrides: [
          platformServicesProvider.overrideWithValue(withBar),
          desktopWindowProvider.overrideWithValue(FakeDesktopWindow()),
        ],
      );
      await tester.tap(barField);
      await tester.enterText(barField, 'volcan');
      await tester.pump();
      await tester.pump();
      await tester.pump(debounce);
      await tester.pumpAndSettle();
      return player;
    }

    testWidgets('the panel lists the group after Episodes and a click plays '
        'from the line', (tester) async {
      final player = await pumpPanel(tester);
      final episodes = find.byKey(const ValueKey('panel-group-episodes'));
      final transcripts = find.byKey(const ValueKey('panel-group-transcripts'));
      expect(transcripts, findsOneWidget);
      expect(
        tester.getTopLeft(episodes).dy,
        lessThan(tester.getTopLeft(transcripts).dy),
      );
      expect(find.text('…hablamos del volcán en la línea 2…'), findsOneWidget);
      await tester.tap(find.text('…hablamos del volcán en la línea 2…'));
      await tester.pumpAndSettle();
      expect(player.playCalls.single.$2.guid, 'Alpha story 2');
    });
  });
}
