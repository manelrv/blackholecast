import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_playback_engine.dart';
import '../support/fake_local_episode_files.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_playback_settings_repository.dart';
import '../support/pump_app.dart';

final podcast = podcastOf('Verification');
final episode = episodeOf('Audible', duration: const Duration(minutes: 10));
const deadline = Duration(minutes: 5);
FakeLocalEpisodeFiles localFile() => FakeLocalEpisodeFiles({
  (podcast.feedUrl, episode.guid): '/fake/episode.mp3',
});

SleepTimer timerOn(
  FakeAsync clock,
  EpisodePlayer player, {
  Future<void> Function()? flush,
}) => SleepTimer(
  player,
  now: clock.getClock(DateTime(2026)).now,
  settings: FakePlaybackSettingsRepository(),
  flush: flush ?? () async {},
);

class FailFirstRestore extends FakePlaybackEngine {
  FailFirstRestore() : super('standard');
  bool failed = false;
  double applied = 1;

  @override
  Future<void> setVolume(double volume) async {
    if (volume == 1 && applied < 1 && !failed) {
      failed = true;
      throw StateError('transient volume write failure');
    }
    applied = volume;
    await super.setVolume(volume);
  }
}

void main() {
  test('S2/S4: restore after pause before pending progress flush, including dispose', () {
    fakeAsync((clock) {
      final player = FakeEpisodePlayer();
      final flushed = Completer<void>();
      final timer = timerOn(clock, player, flush: () => flushed.future);
      try {
        unawaited(player.play(podcast, episode));
        timer.start(deadline);
        clock.elapse(deadline);
        expect(player.state.playing, isFalse);
        unawaited(player.resume());
        clock.flushMicrotasks();
        expect(player.state.playing, isTrue);
        final onResume = player.volumeCalls.last;
        unawaited(timer.dispose());
        clock.flushMicrotasks();
        expect(
          [onResume, player.volumeCalls.last],
          [1.0, 1.0],
          reason: 'neither resume nor dispose must wait for storage',
        );
      } finally {
        unawaited(timer.dispose());
        flushed.complete();
        clock.flushMicrotasks();
      }
    });
  });

  test('S3/S4: a transient restore error cannot leave resumed audio quiet', () {
    fakeAsync((clock) {
      final engine = FailFirstRestore();
      final player = JustAudioEpisodePlayer(
        engine: engine,
        localFiles: localFile(),
      );
      final timer = timerOn(clock, player);
      try {
        unawaited(player.play(podcast, episode));
        clock.flushMicrotasks();
        unawaited(engine.startedPlaying());
        clock.elapse(Duration.zero);
        expect(player.state.audioStarted, isTrue);
        expect(player.state.playing, isTrue);
        timer.start(deadline);
        clock.elapse(deadline - const Duration(seconds: 15));
        expect(engine.applied, closeTo(0.5, 0.02));
        timer.cancel();
        clock.flushMicrotasks();
        final afterCancel = engine.applied;
        final alternate = FakePlaybackEngine('effects');
        player.selectEngine(alternate);
        player.selectEngine(engine);
        clock.flushMicrotasks();
        expect(
          [afterCancel, engine.applied],
          [1.0, 1.0],
          reason: 'restore must not remain lost across engine selection',
        );
        unawaited(alternate.dispose());
      } finally {
        unawaited(timer.dispose());
        unawaited(player.dispose());
        clock.flushMicrotasks();
      }
    });
  });

  test(
    'S3: an explicit resume during a fade cancels it on the real playback core',
    () {
      fakeAsync((clock) {
        final engine = FakePlaybackEngine('standard');
        final player = JustAudioEpisodePlayer(
          engine: engine,
          localFiles: localFile(),
        );
        final timer = timerOn(clock, player);
        try {
          unawaited(player.play(podcast, episode));
          clock.flushMicrotasks();
          unawaited(engine.startedPlaying());
          clock.elapse(Duration.zero);
          expect(player.state.audioStarted, isTrue);
          timer.start(deadline);
          clock.elapse(deadline - const Duration(seconds: 15));
          expect(engine.volumes.last, closeTo(0.5, 0.02));
          unawaited(player.resume());
          clock.flushMicrotasks();
          expect(engine.volumes.last, 1.0);
        } finally {
          unawaited(timer.dispose());
          unawaited(player.dispose());
          clock.flushMicrotasks();
        }
      });
    },
  );

  test(
    'S2/S3: a 60-second outro skip still fades before the effective end',
    () async {
      final engine = FakePlaybackEngine('standard');
      final repo = FakePodcastPlaybackSettingsRepository();
      final withOutro = JustAudioEpisodePlayer(
        engine: engine,
        podcastSettings: repo,
        localFiles: localFile(),
      );
      final timer = SleepTimer(
        withOutro,
        flush: () async {},
        settings: FakePlaybackSettingsRepository(),
      );
      addTearDown(() async {
        await timer.dispose();
        await withOutro.dispose();
      });
      await repo.setSkipOutro(podcast.feedUrl, 60);
      await withOutro.play(podcast, episode);
      await engine.startedPlaying();
      expect(withOutro.state.audioStarted, isTrue);
      timer.startAtEndOfEpisode();
      engine.positionCtl.add(const Duration(minutes: 8, seconds: 45));
      await pumpEventQueue();
      expect(withOutro.state.playing, isTrue);
      final beforeOutro = List<double>.of(engine.volumes);
      engine.positionCtl.add(const Duration(minutes: 9));
      await pumpEventQueue();
      expect(
        withOutro.state.completed,
        isTrue,
        reason: 'effective end is 9:00',
      );
      expect(beforeOutro, isNotEmpty);
      expect(beforeOutro.last, closeTo(0.5, 0.02));
    },
  );

  test('a radio reconnect during the fade is not a Play: the fade goes on', () {
    fakeAsync((clock) {
      final engine = FakePlaybackEngine('radio');
      final player = JustAudioEpisodePlayer(engine: engine);
      final timer = timerOn(clock, player);
      try {
        unawaited(
          player.playStation(
            const RadioStation(
              id: 'a',
              name: 'A',
              streamUrl: 'https://radio.test/a',
            ),
          ),
        );
        clock.flushMicrotasks();
        engine.statusCtl.add(const EngineStatus(playing: true));
        clock.flushMicrotasks();
        // A Play before the timer bumps the counter the reconnect rebuilds.
        unawaited(player.resume());
        clock.flushMicrotasks();
        final loadId = player.state.loadId;
        timer.start(deadline);
        clock.elapse(deadline - const Duration(seconds: 15));
        expect(engine.volumes.last, closeTo(0.5, 0.02));

        // The stream drops and the player reconnects to the same station.
        engine.statusCtl.add(
          const EngineStatus(playing: false, completed: true),
        );
        clock.elapse(const Duration(seconds: 1));
        clock.flushMicrotasks();
        expect(engine.liveLoads, hasLength(2));
        expect(player.state.loadId, loadId);
        engine.statusCtl.add(const EngineStatus(playing: true));
        clock.flushMicrotasks();

        expect(
          engine.volumes.last,
          lessThan(0.5),
          reason: 'the ramp continues, it was not cancelled',
        );
        expect(engine.volumes.every((v) => v < 1.0), isTrue);
      } finally {
        unawaited(timer.dispose());
        unawaited(player.dispose());
        clock.flushMicrotasks();
      }
    });
  });

  test('a hand-over between engines keeps resumeCount and the fade', () {
    fakeAsync((clock) {
      final standard = FakePlaybackEngine('standard');
      final effects = FakePlaybackEngine('effects');
      final player = JustAudioEpisodePlayer(
        engine: standard,
        localFiles: localFile(),
      );
      final timer = timerOn(clock, player);
      try {
        unawaited(player.play(podcast, episode));
        clock.flushMicrotasks();
        unawaited(standard.startedPlaying());
        clock.elapse(Duration.zero);
        unawaited(player.resume());
        clock.flushMicrotasks();
        final count = player.state.resumeCount;
        expect(count, 1);
        timer.start(deadline);
        clock.elapse(deadline - const Duration(seconds: 15));
        expect(standard.volumes.last, closeTo(0.5, 0.02));

        unawaited(player.handOver(effects));
        clock.flushMicrotasks();
        unawaited(effects.startedPlaying());
        clock.elapse(const Duration(seconds: 1));
        expect(player.state.resumeCount, count);
        expect(effects.volumes.last, lessThan(0.5));
        expect(effects.volumes.every((v) => v < 1.0), isTrue);
      } finally {
        unawaited(timer.dispose());
        unawaited(player.dispose());
        clock.flushMicrotasks();
      }
    });
  });
}
