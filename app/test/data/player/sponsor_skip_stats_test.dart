import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/listening_stats_accumulator.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_episode_player_test.dart'
    show ControlledAudio, episode, podcast;
import '../../support/fake_episode_chapters.dart';
import '../../support/fake_listening_stats_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';

Duration ms(int n) => Duration(milliseconds: n);

class OptimisticAudio extends ControlledAudio {
  final ack = Completer<void>();
  @override
  Future<void> seek(Duration? position, {int? index}) async {
    await super.seek(position, index: index);
    positionCtl.add(position!);
    if (position == ms(120000)) await ack.future;
  }
}

void main() {
  Future<void> boot(
    ControlledAudio audio,
    JustAudioEpisodePlayer player,
  ) async {
    final load = player.play(podcast, episode('ep'));
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(ms(180000));
    await load;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    await pumpEventQueue();
  }

  JustAudioEpisodePlayer playerFor(
    ControlledAudio audio, {
    bool tail = false,
    int intro = 0,
    bool on = true,
  }) {
    final player = JustAudioEpisodePlayer(
      audio: audio,
      podcastSettings: FakePodcastPlaybackSettingsRepository()
        ..seed(
          podcast.feedUrl,
          PodcastPlaybackSettings(
            skipSponsorChapters: on,
            skipIntroSeconds: intro,
          ),
        ),
      chapters: FakeEpisodeChapters()
        ..set(podcast.feedUrl, 'ep', [
          Chapter(start: Duration.zero, title: 'Main'),
          Chapter(start: ms(60000), title: 'Ad break'),
          if (!tail) Chapter(start: ms(120000), title: 'Back to show'),
        ]),
    );
    addTearDown(player.dispose);
    return player;
  }

  Future<void> tick(ControlledAudio audio, int n) async {
    audio.positionCtl.add(ms(n));
    await pumpEventQueue();
  }

  for (final tail in [false, true]) {
    test(
      'S2 skip_saved but not listened for skipped time (tail=$tail)',
      () async {
        final audio = OptimisticAudio()..dataOnLoad = true;
        final player = playerFor(audio, tail: tail);
        await boot(audio, player);
        await tick(audio, 59900);
        final repo = FakeListeningStatsRepository();
        final acc = ListeningStatsAccumulator(player, repo);
        addTearDown(acc.dispose);
        try {
          await tick(audio, 60100);
        } finally {
          audio.ack.complete();
          await pumpEventQueue();
        }
        await acc.flush();
        final expected = tail ? 119900 : 59900;
        expect(player.state.skipped, ms(expected));
        expect(repo.totals.values.single, [200, 0, expected]);
      },
    );
  }

  test(
    'S2 intro seek that lands inside a sponsor is not natural entry',
    () async {
      final audio = ControlledAudio()..dataOnLoad = true;
      final player = playerFor(audio, intro: 75);
      await boot(audio, player);
      await tick(audio, 75100);
      expect(audio.seekCalls, [ms(75000)]);
    },
  );

  test(
    'S2 playing across chapter start after a seek just before is natural entry',
    () async {
      final audio = ControlledAudio()..dataOnLoad = true;
      final player = playerFor(audio);
      await boot(audio, player);
      await player.seek(ms(59500));
      await tick(audio, 59500);
      await tick(audio, 59900);
      await tick(audio, 60100);
      expect(audio.seekCalls, [ms(59500), ms(120000)]);
    },
  );
  test('feature-off control: normal play is not counted twice', () async {
    final audio = OptimisticAudio()..dataOnLoad = true;
    final player = playerFor(audio, on: false);
    await boot(audio, player);
    await tick(audio, 59900);
    final repo = FakeListeningStatsRepository();
    final acc = ListeningStatsAccumulator(player, repo);
    addTearDown(acc.dispose);
    await tick(audio, 60100);
    await acc.flush();
    expect(repo.totals.values.single, [200, 0, 0]);
    expect(audio.seekCalls, isEmpty);
  });

  test('feature-off control: intro skip stays at its landing', () async {
    final audio = ControlledAudio()..dataOnLoad = true;
    final player = playerFor(audio, intro: 75, on: false);
    await boot(audio, player);
    await tick(audio, 75100);
    expect(audio.seekCalls, [ms(75000)]);
  });
}
