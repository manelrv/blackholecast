import 'package:blackholecast/data/player/android_effects.dart';
import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:flutter_test/flutter_test.dart';

import 'just_audio_episode_player_test.dart' show ControlledAudio;

/// Android effects on a live station (D52): silence trimming is off for the
/// stream (it would drop live audio and means nothing without a timeline);
/// voice boost stays as the user set it; the podcasts after it get their
/// effects back.
class _RecordingEffects implements AndroidEffects {
  final log = <String>[];

  @override
  Future<void> setBoost(bool enabled) async => log.add('boost($enabled)');

  @override
  Future<void> setSkipSilence(bool enabled) async => log.add('skip($enabled)');

  @override
  Future<void> setSkipSilenceParameters(SkipSilenceParameters p) async =>
      log.add('params(${p.maxSilenceToKeep.inMilliseconds})');

  @override
  Future<void> flushPipeline() async => log.add('flush');

  @override
  Future<Duration> skippedSilence() async => Duration.zero;
}

void main() {
  late ControlledAudio audio;
  late _RecordingEffects android;
  late InMemoryPlaybackEffects effects;
  late JustAudioEngine engine;

  Future<void> start(PlaybackEffects initial, {bool clear = true}) async {
    audio = ControlledAudio();
    android = _RecordingEffects();
    effects = InMemoryPlaybackEffects(initial);
    engine = JustAudioEngine(
      audio: audio,
      android: android,
      effects: effects,
      flushTimeout: const Duration(milliseconds: 20),
    );
    await pumpEventQueue();
    if (clear) android.log.clear();
  }

  tearDown(() async => engine.dispose());

  Future<void> loadLive() async {
    final loaded = engine.loadLive('https://live.test/uno');
    await pumpEventQueue();
    audio.setUrlCompleters.last.complete(null);
    await loaded;
  }

  Future<void> loadEpisode() async {
    final loaded = engine.loadUrl('https://cdn.test/a.mp3');
    await pumpEventQueue();
    audio.setUrlCompleters.last.complete(null);
    await loaded;
  }

  test(
    'a podcast with trimming on: the effects are applied as before',
    () async {
      await start(
        const PlaybackEffects(trim: TrimLevel.medium, boost: true),
        clear: false,
      );
      await loadEpisode();
      expect(android.log, contains('skip(true)'));
      expect(android.log, contains('boost(true)'));
    },
  );

  test(
    'a live station plays with silence trimming off, boost as set',
    () async {
      await start(const PlaybackEffects(trim: TrimLevel.medium, boost: true));
      await loadEpisode();
      android.log.clear();
      await loadLive();
      expect(android.log, ['skip(false)']);
      expect(android.log, isNot(contains('skip(true)')));
    },
  );

  test('boost alone reaches a station, trimming never does', () async {
    await start(PlaybackEffects.none);
    await loadLive();
    effects.set(const PlaybackEffects(trim: TrimLevel.strong, boost: true));
    await pumpEventQueue();
    expect(android.log, contains('boost(true)'));
    expect(android.log, isNot(contains('skip(true)')));
    expect(android.log.any((e) => e.startsWith('params')), isFalse);
  });

  test('the next podcast gets silence trimming back', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    await loadLive();
    expect(android.log, isNot(contains('skip(true)')));
    android.log.clear();
    await loadEpisode();
    expect(android.log, contains('skip(true)'));
  });
}
