import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_playback_engine.dart';
import 'just_audio_episode_player_test.dart' show ControlledAudio;

/// The output volume the sleep timer fades: engine seam and playback core.
void main() {
  test('the standard engine passes the volume to just_audio', () async {
    final audio = ControlledAudio();
    final engine = JustAudioEngine(audio: audio);
    await engine.setVolume(0.3);
    await engine.setVolume(1);
    expect(audio.volumes, [0.3, 1.0]);
  });

  group('core player', () {
    late FakePlaybackEngine standard;
    late FakePlaybackEngine other;
    late JustAudioEpisodePlayer player;

    setUp(() {
      standard = FakePlaybackEngine('standard');
      other = FakePlaybackEngine('other');
      player = JustAudioEpisodePlayer(engine: standard);
    });
    tearDown(() => player.dispose());

    test('forwards the volume, clamped to 0..1 (NaN is 1)', () async {
      await player.setVolume(0.5);
      await player.setVolume(-3);
      await player.setVolume(7);
      await player.setVolume(double.nan);
      expect(standard.volumes, [0.5, 0.0, 1.0, 1.0]);
    });

    test('a failing write is not a playback error', () async {
      final failing = _FailingVolume();
      final p = JustAudioEpisodePlayer(engine: failing);
      addTearDown(p.dispose);
      await p.setVolume(0.5);
      expect(p.state.error, isNull);
    });

    test('an engine chosen later gets the volume in force', () async {
      await player.setVolume(0.25);
      player.selectEngine(other);
      await pumpEventQueue();
      expect(other.volumes, [0.25]);
      // Back to the first engine: it was told 0.25 already, and the new
      // value reaches the one in use.
      await player.setVolume(1);
      expect(other.volumes, [0.25, 1.0]);
      player.selectEngine(standard);
      await pumpEventQueue();
      expect(standard.volumes, [0.25, 1.0]);
    });

    test('at full volume a new engine is not written to', () async {
      player.selectEngine(other);
      await pumpEventQueue();
      expect(other.volumes, isEmpty);
    });
  });
}

class _FailingVolume extends FakePlaybackEngine {
  _FailingVolume() : super('failing');

  @override
  Future<void> setVolume(double volume) async => throw StateError('no volume');
}
