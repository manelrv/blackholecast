import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_repository.dart';

void main() {
  late AppDatabase db;
  late FakeEpisodePlayer player;
  var sessions = 0;
  var created = 0;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    player = FakeEpisodePlayer();
    sessions = 0;
    created = 0;
  });
  tearDown(() => db.close());

  Future<List<Override>> boot({
    required Future<EpisodeAudioHandler> Function(
      EpisodeAudioHandler Function() builder,
    )
    initService,
    Future<void> Function(EpisodePlayer)? setUpSession,
  }) => bootstrapAudio(
    database: db,
    createPlayer: (_) {
      created++;
      return player;
    },
    initService: initService,
    setUpSession: setUpSession ?? (_) async => sessions++,
  );

  test('wires the handler and the session over one player', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(created, 1);
    expect(sessions, 1);
    expect(container.read(episodePlayerProvider), same(player));
    expect(container.read(databaseProvider), same(db));
    expect(container.read(audioHandlerProvider), isA<EpisodeAudioHandler>());
  });

  test('a failing AudioService.init still yields the shared player', () async {
    final overrides = await boot(
      initService: (_) async => throw StateError('no service'),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(created, 1, reason: 'the player is created once and reused');
    expect(container.read(episodePlayerProvider), same(player));
    expect(container.read(databaseProvider), same(db));
    expect(container.read(listeningProgressProvider), isNotNull);
    expect(() => container.read(audioHandlerProvider), throwsA(anything));
    expect(sessions, 1, reason: 'the session policy still applies');
  });

  test('a failing session setup keeps the handler and the player', () async {
    final overrides = await boot(
      initService: (builder) async => builder(),
      setUpSession: (_) async => throw StateError('no session'),
    );
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    expect(container.read(audioHandlerProvider), isA<EpisodeAudioHandler>());
    expect(container.read(episodePlayerProvider), same(player));
  });

  test('the handler skips by the settings stored in the database', () async {
    final overrides = await boot(initService: (builder) async => builder());
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    final handler = container.read(audioHandlerProvider);
    await container.read(playbackSettingsRepositoryProvider).setSkipForward(90);
    await pumpEventQueue();
    await player.play(
      Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P'),
      Episode(
        guid: 'g',
        title: 'E',
        enclosure: Enclosure(url: Uri.parse('https://x.test/e.mp3')),
        duration: const Duration(minutes: 30),
      ),
    );
    await handler.fastForward();
    expect(player.seekCalls, [const Duration(seconds: 90)]);
    expect(
      await container.read(playbackSettingsRepositoryProvider).watch().first,
      const PlaybackSettings(skipForward: 90),
    );
  });

  testWidgets('the app builds after a failed init', (tester) async {
    final overrides = await boot(
      initService: (_) async => throw StateError('no service'),
    );
    await tester.pumpWidget(
      ProviderScope(
        // The bootstrap database is real; keep the screen off it.
        overrides: [
          ...overrides,
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          playbackSettingsRepositoryProvider.overrideWithValue(
            FakePlaybackSettingsRepository(),
          ),
        ],
        child: const BlackholeCastApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BlackholeCastApp), findsOneWidget);
  });
}
