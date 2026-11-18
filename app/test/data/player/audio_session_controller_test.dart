import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:blackholecast/data/player/audio_session_controller.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';

void main() {
  late FakeEpisodePlayer player;
  late StreamController<AudioInterruptionEvent> interruptions;
  late StreamController<void> noisy;
  late AudioSessionController controller;
  final podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');
  final episode = Episode(
    guid: 'A',
    title: 'A',
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/A.mp3')),
  );

  Future<void> interrupt(bool begin, AudioInterruptionType type) async {
    interruptions.add(AudioInterruptionEvent(begin, type));
    await pumpEventQueue();
  }

  setUp(() async {
    player = FakeEpisodePlayer();
    interruptions = StreamController<AudioInterruptionEvent>.broadcast();
    noisy = StreamController<void>.broadcast();
    controller = AudioSessionController(
      player,
      interruptions: interruptions.stream,
      becomingNoisy: noisy.stream,
    );
    await player.play(podcast, episode);
  });
  tearDown(() async {
    await controller.dispose();
    await interruptions.close();
    await noisy.close();
  });

  test('a pausing interruption pauses; its end resumes', () async {
    await interrupt(true, AudioInterruptionType.pause);
    expect(player.pauseCalls, 1);
    expect(player.state.playing, isFalse);
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 1);
    expect(player.state.playing, isTrue);
  });

  test(
    'an unknown interruption pauses and does not resume at its end',
    () async {
      await interrupt(true, AudioInterruptionType.unknown);
      expect(player.pauseCalls, 1);
      await interrupt(false, AudioInterruptionType.unknown);
      expect(player.resumeCalls, 0);
    },
  );

  test('does not resume what was not playing before', () async {
    await player.pause();
    player.pauseCalls = 0;
    await interrupt(true, AudioInterruptionType.pause);
    expect(player.pauseCalls, 0);
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 0);
  });

  test('a second begin keeps the resume intent', () async {
    await interrupt(true, AudioInterruptionType.pause);
    await interrupt(true, AudioInterruptionType.pause);
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 1);
  });

  test('does not resume twice after one interruption', () async {
    await interrupt(true, AudioInterruptionType.pause);
    await interrupt(false, AudioInterruptionType.pause);
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 1);
  });

  test('duck interruptions are ignored', () async {
    await interrupt(true, AudioInterruptionType.duck);
    await interrupt(false, AudioInterruptionType.duck);
    expect(player.pauseCalls, 0);
    expect(player.resumeCalls, 0);
    expect(player.state.playing, isTrue);
  });

  test('becoming noisy pauses and never resumes by itself', () async {
    noisy.add(null);
    await pumpEventQueue();
    expect(player.pauseCalls, 1);
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 0);
  });

  test(
    'becoming noisy while an interruption is open cancels the resume',
    () async {
      await interrupt(true, AudioInterruptionType.pause);
      noisy.add(null);
      await pumpEventQueue();
      await interrupt(false, AudioInterruptionType.pause);
      expect(player.resumeCalls, 0);
    },
  );

  test('becoming noisy with nothing playing does nothing', () async {
    await player.pause();
    player.pauseCalls = 0;
    noisy.add(null);
    await pumpEventQueue();
    expect(player.pauseCalls, 0);
  });

  final other = Episode(
    guid: 'B',
    title: 'B',
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/B.mp3')),
  );

  test(
    'a replacement episode paused after the interruption is not resumed',
    () async {
      await interrupt(true, AudioInterruptionType.pause);
      await player.play(podcast, other); // the user plays B
      await pumpEventQueue();
      await player.pause(); // and pauses it
      await pumpEventQueue();
      player.resumeCalls = 0;
      await interrupt(false, AudioInterruptionType.pause);
      expect(player.resumeCalls, 0);
      expect(player.state.playing, isFalse);
    },
  );

  test('a replacement episode still playing is left alone', () async {
    await interrupt(true, AudioInterruptionType.pause);
    await player.play(podcast, other);
    await pumpEventQueue();
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 0);
    expect(player.state.episode, same(other));
  });

  test('the same episode played again (new load) is not resumed', () async {
    await interrupt(true, AudioInterruptionType.pause);
    await player.play(podcast, episode);
    await pumpEventQueue();
    await player.pause();
    await pumpEventQueue();
    await interrupt(false, AudioInterruptionType.pause);
    expect(player.resumeCalls, 0);
  });

  test(
    'the user playing then pausing during the interruption cancels the resume',
    () async {
      await interrupt(true, AudioInterruptionType.pause);
      await player.resume();
      await pumpEventQueue();
      await player.pause();
      await pumpEventQueue();
      player.resumeCalls = 0;
      await interrupt(false, AudioInterruptionType.pause);
      expect(player.resumeCalls, 0);
    },
  );

  test(
    'an error during the interruption is not retried by the resume',
    () async {
      await interrupt(true, AudioInterruptionType.pause);
      player.emit(player.state.copyWith(error: 'boom'));
      await pumpEventQueue();
      await interrupt(false, AudioInterruptionType.pause);
      expect(player.resumeCalls, 0);
    },
  );

  test('dispose stops listening', () async {
    await controller.dispose();
    expect(interruptions.hasListener, isFalse);
    expect(noisy.hasListener, isFalse);
  });
}
