import 'dart:io';

import 'package:blackholecast/app/bootstrap.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_background_refresh_scheduler.dart';
import '../support/fake_downloader.dart';
import '../support/fake_episode_player.dart';
import '../support/pump_app.dart';

class VolumeTracingPlayer extends FakeEpisodePlayer {
  var output = 1.0;

  @override
  Future<void> setVolume(double volume) async => output = volume;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'S4: disposing the bootstrapped provider restores full volume',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      final dir = await Directory.systemTemp.createTemp('fade_disposal');
      final player = VolumeTracingPlayer();
      addTearDown(() async {
        await player.dispose();
        await db.close();
        await dir.delete(recursive: true);
      });
      final overrides = await bootstrapAudio(
        database: db,
        downloader: FakeDownloader(dir.path),
        createPlayer: (_, _, _) => player,
        initService: (_) async =>
            throw StateError('no background audio in test'),
        setUpSession: (_) async {},
        refreshScheduler: FakeBackgroundRefreshScheduler(),
        createClient: () => MockClient((_) async => http.Response('', 200)),
      );
      final scope = ProviderContainer(overrides: overrides);
      final timer = scope.read(sleepTimerProvider);
      addTearDown(timer.dispose);
      final podcast = podcastOf('Verification');
      final episode = episodeOf(
        'Audible',
        duration: const Duration(minutes: 10),
      );
      await player.play(podcast, episode);
      await pumpEventQueue();
      timer.startAtEndOfEpisode();
      player.emit(
        player.state.copyWith(
          position: const Duration(minutes: 9, seconds: 45),
        ),
      );
      await pumpEventQueue();
      final before = player.output;
      scope.dispose();
      await pumpEventQueue();
      expect(before, 0.5);
      expect(player.output, 1.0);
    },
  );
}
