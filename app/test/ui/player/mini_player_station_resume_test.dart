import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/radio/last_station_store.dart';
import 'package:blackholecast/domain/continue_listening.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/radio.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_radio.dart';

final _podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
final _episode = Episode(
  guid: 'Last',
  title: 'Last',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/last.mp3')),
  duration: const Duration(minutes: 40),
);
const _kexp = RadioStation(
  id: 'kexp',
  name: 'KEXP',
  streamUrl: 'https://radio.test/kexp',
  favicon: 'https://radio.test/kexp.png',
);
final _noon = DateTime.utc(2026, 12, 16, 12);

/// S4.8: with nothing loaded the mini player is ready with whatever played
/// last, an episode (D49) or a station; Play on a station plays it live.
void main() {
  late FakeEpisodePlayer player;
  late List<(Podcast, Episode)> taps;

  setUp(() {
    player = FakeEpisodePlayer();
    taps = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    required LastStationStore store,
    List<ContinueItem> items = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          playbackStateProvider.overrideWith((ref) => player.states),
          continueListeningProvider.overrideWithValue(items),
          lastStationStoreProvider.overrideWithValue(store),
          stationTapProvider.overrideWithValue(
            (station) => player.playStation(station),
          ),
          episodeTapProvider.overrideWithValue(
            (podcast, episode) => taps.add((podcast, episode)),
          ),
        ],
        child: MaterialApp(
          theme: BhcTheme.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(body: MiniPlayer()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  MemoryLastStationStore kexpStore([DateTime? at]) =>
      MemoryLastStationStore(LastStation(_kexp, at ?? _noon));

  testWidgets('the station that played last is ready, live, nothing loaded', (
    tester,
  ) async {
    await pump(tester, store: kexpStore());

    expect(find.text('KEXP'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-badge')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(player.playCalls, isEmpty);
    expect(player.stationCalls, isEmpty, reason: 'nothing loads on open');
  });

  testWidgets('Play plays the station live', (tester) async {
    await pump(tester, store: kexpStore());

    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(player.stationCalls, [_kexp]);
    expect(taps, isEmpty);
  });

  testWidgets('tapping the bar plays the station too', (tester) async {
    await pump(tester, store: kexpStore());
    await tester.tap(find.text('KEXP'));
    await tester.pump();
    expect(player.stationCalls, [_kexp]);
  });

  testWidgets('a station played after the episode wins', (tester) async {
    await pump(
      tester,
      store: kexpStore(_noon.add(const Duration(minutes: 1))),
      items: [
        ContinueItem(_podcast, _episode, Duration.zero, updatedAt: _noon),
      ],
    );
    expect(find.text('KEXP'), findsOneWidget);
    expect(find.textContaining('Last'), findsNothing);
  });

  testWidgets('an episode played after the station wins', (tester) async {
    await pump(
      tester,
      store: kexpStore(_noon.subtract(const Duration(minutes: 1))),
      items: [
        ContinueItem(
          _podcast,
          _episode,
          const Duration(minutes: 10),
          updatedAt: _noon,
        ),
      ],
    );
    expect(find.textContaining('Last'), findsOneWidget);
    expect(find.text('KEXP'), findsNothing);
    await tester.tap(find.byTooltip('Play'));
    expect(taps, [(_podcast, _episode)]);
  });

  testWidgets('a corrupt stored snapshot falls back to the episode', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.runAsync(() async {
      await db
          .into(db.settings)
          .insert(
            SettingsCompanion(
              key: const Value('radio_last_station'),
              value: const Value('{"id":'),
            ),
          );
      await pump(
        tester,
        store: SettingsLastStationStore(db),
        items: [
          ContinueItem(_podcast, _episode, Duration.zero, updatedAt: _noon),
        ],
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    });
    expect(find.textContaining('Last'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-badge')), findsNothing);
  });

  testWidgets('a loaded item replaces the ready station', (tester) async {
    await pump(tester, store: kexpStore());
    await player.play(_podcast, _episode);
    await tester.pump();
    expect(find.byKey(const ValueKey('live-badge')), findsNothing);
    expect(find.textContaining('Last'), findsOneWidget);
  });
}
