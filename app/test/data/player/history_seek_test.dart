import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/listening_history_recorder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_history_repository.dart';
import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;

class _OptimisticSeekAudio extends ControlledAudio {
  final seekAck = Completer<void>();

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    // just_audio publishes the new event/position before awaiting platform seek.
    positionCtl.add(position!);
    await seekAck.future;
  }
}

void main() {
  test('a seek target reported before the platform acknowledges it is not playback (history)', () async {
    final audio = _OptimisticSeekAudio();
    final player = JustAudioEpisodePlayer(audio: audio);
    addTearDown(player.dispose);
    final history = FakeHistoryRepository();
    final recorder = ListeningHistoryRecorder(player, history);
    addTearDown(recorder.dispose);
    final load = player.play(podcast, episode('ep'));
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(const Duration(minutes: 3));
    await load;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    await pumpEventQueue();
    expect(player.state.playing && !player.state.loading, isTrue);
    final seek = player.seek(const Duration(seconds: 45));
    try {
      await pumpEventQueue();
      await recorder.flush();
      expect(history.recorded, isEmpty);
    } finally {
      audio.seekAck.complete();
      await seek;
    }
    expect(history.recorded, isEmpty);
  });
}
