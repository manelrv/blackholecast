import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_chapters.dart';
import 'just_audio_episode_player_test.dart' show ControlledAudio;

/// Chapters in the player (S8).
void main() {
  late ControlledAudio audio;
  late FakeEpisodeChapters finder;
  late JustAudioEpisodePlayer player;

  final feed = Uri.parse('https://a.test/feed');
  final podcast = Podcast(feedUrl: feed, title: 'A');
  Episode episode(String id) => Episode(
    guid: id,
    title: id,
    enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
  );
  final one = [
    const Chapter(start: Duration.zero, title: 'Intro'),
    const Chapter(start: Duration(minutes: 1), title: 'Main'),
  ];

  setUp(() {
    audio = ControlledAudio();
    finder = FakeEpisodeChapters();
    player = JustAudioEpisodePlayer(audio: audio, chapters: finder);
  });
  tearDown(() => player.dispose());

  test('the chapters of the episode join the state after it loads', () async {
    finder.set(feed, 'e1', one);
    final seen = <PlaybackState>[];
    final sub = player.states.listen(seen.add);
    unawaited(player.play(podcast, episode('e1')));
    await pumpEventQueue();
    expect(finder.loadCalls, [(feed, 'e1')]);
    expect(player.state.chapters, one);
    expect(player.state.chapter?.title, 'Intro');
    // The load is still going: chapters do not wait for the audio.
    expect(player.state.loading, isTrue);
    expect(seen.where((s) => s.chapters.isNotEmpty), isNotEmpty);
    await sub.cancel();
  });

  test('chapters follow the position', () async {
    finder.set(feed, 'e1', one);
    unawaited(player.play(podcast, episode('e1')));
    await pumpEventQueue();
    audio.positionCtl.add(const Duration(minutes: 5));
    await pumpEventQueue();
    expect(player.state.chapter?.title, 'Main');
  });

  test(
    'an episode without chapters has none and emits no extra state',
    () async {
      unawaited(player.play(podcast, episode('e1')));
      await pumpEventQueue();
      expect(player.state.chapters, isEmpty);
      expect(player.state.chapter, isNull);
    },
  );

  test('a new episode starts with no chapters, then gets its own', () async {
    finder.set(feed, 'e1', one);
    finder.set(feed, 'e2', [
      const Chapter(start: Duration.zero, title: 'Other'),
    ]);
    unawaited(player.play(podcast, episode('e1')));
    await pumpEventQueue();
    final gate = Completer<void>();
    finder.loadGate = gate.future;
    unawaited(player.play(podcast, episode('e2')));
    await pumpEventQueue();
    expect(player.state.chapters, isEmpty, reason: 'nothing of e1 is shown');
    gate.complete();
    await pumpEventQueue();
    expect(player.state.chapters.single.title, 'Other');
  });

  test(
    'chapters that arrive after another episode was loaded are dropped',
    () async {
      finder.set(feed, 'e1', one);
      final gate = Completer<void>();
      finder.loadGate = gate.future;
      unawaited(player.play(podcast, episode('e1')));
      await pumpEventQueue();
      finder.loadGate = null;
      unawaited(player.play(podcast, episode('e2')));
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();
      expect(player.state.episode?.guid, 'e2');
      expect(player.state.chapters, isEmpty);
    },
  );

  test('a failing chapters lookup does not disturb playback', () async {
    finder.loadError = StateError('boom');
    unawaited(player.play(podcast, episode('e1')));
    await pumpEventQueue();
    expect(player.state.chapters, isEmpty);
    expect(player.state.error, isNull);
    expect(audio.setUrlCalls, ['https://cdn.test/e1.mp3']);
  });

  test('without a chapters finder playback is as before', () async {
    final plain = JustAudioEpisodePlayer(audio: ControlledAudio());
    unawaited(plain.play(podcast, episode('e1')));
    await pumpEventQueue();
    expect(plain.state.chapters, isEmpty);
    expect(plain.state.loading, isTrue);
    await plain.dispose();
  });

  test('seek keeps the chapters', () async {
    finder.set(feed, 'e1', one);
    unawaited(player.play(podcast, episode('e1')));
    await pumpEventQueue();
    await player.seek(const Duration(minutes: 3));
    expect(player.state.chapters, one);
    expect(player.state.chapter?.title, 'Main');
  });

  test(
    'an early position report right after a chapter seek keeps it',
    () async {
      finder.set(feed, 'e1', one);
      unawaited(player.play(podcast, episode('e1')));
      await pumpEventQueue();
      await player.seek(const Duration(minutes: 1));
      audio.positionCtl.add(const Duration(seconds: 59, milliseconds: 800));
      await pumpEventQueue();
      expect(player.state.chapter?.title, 'Main');
      audio.positionCtl.add(const Duration(seconds: 60, milliseconds: 100));
      await pumpEventQueue();
      audio.positionCtl.add(const Duration(seconds: 59, milliseconds: 800));
      await pumpEventQueue();
      expect(player.state.chapter?.title, 'Main');
      audio.positionCtl.add(const Duration(seconds: 59, milliseconds: 600));
      await pumpEventQueue();
      expect(player.state.chapter?.title, 'Intro');
    },
  );

  test(
    'a seek does not outlive its episode: nothing carries over a load',
    () async {
      finder.set(feed, 'e1', one);
      unawaited(player.play(podcast, episode('e1')));
      await pumpEventQueue();
      await player.seek(const Duration(minutes: 1));
      unawaited(player.play(podcast, episode('e2')));
      await pumpEventQueue();
      expect(player.state.chapters, isEmpty);
      expect(player.state.chapter, isNull);
      expect(player.state.position, Duration.zero);
    },
  );
}
