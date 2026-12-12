import 'dart:async';

import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import 'episode_audio_handler_test.dart'
    show cover, art, episodeWith, podcastWith;

void main() {
  final file = Uri.parse('file:///cache/covers/cover.jpg');
  late FakeEpisodePlayer player;
  late List<Uri> asked;
  late Completer<Uri?> answer;
  late EpisodeAudioHandler handler;

  setUp(() {
    player = FakeEpisodePlayer();
    asked = [];
    answer = Completer<Uri?>();
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      coverFile: (remote) {
        asked.add(remote);
        return answer.future;
      },
    );
  });
  tearDown(() => handler.dispose());

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('plays with the remote art first, then switches to the file', () async {
    await player.play(podcastWith(), episodeWith());
    await settle();
    expect(handler.mediaItem.value!.artUri, cover);
    expect(player.state.playing, isTrue);
    expect(asked, [cover]);

    answer.complete(file);
    await settle();
    expect(handler.mediaItem.value!.artUri, file);

    // Later ticks keep the file, they do not bring the remote URL back.
    player.emit(player.state.copyWith(position: const Duration(seconds: 5)));
    player.emit(player.state.copyWith(duration: const Duration(minutes: 1)));
    await settle();
    expect(handler.mediaItem.value!.artUri, file);
    expect(asked, [cover]);
  });

  test('not cached keeps the remote URL', () async {
    await player.play(podcastWith(), episodeWith());
    answer.complete(null);
    await settle();
    expect(handler.mediaItem.value!.artUri, cover);
  });

  test('a failing lookup keeps the remote URL', () async {
    await player.play(podcastWith(), episodeWith());
    answer.completeError(Exception('disk'));
    await settle();
    expect(handler.mediaItem.value!.artUri, cover);
  });

  test('the episode image is looked up, else the podcast image', () async {
    await player.play(podcastWith(), episodeWith(imageUrl: art));
    await settle();
    expect(asked, [art]);
  });

  test('a late answer for a previous episode is ignored', () async {
    final late = EpisodeAudioHandler(
      player,
      flush: () async {},
      coverFile: (remote) async {
        if (remote == art) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        return remote == art ? Uri.parse('file:///cache/stale.jpg') : file;
      },
    );
    addTearDown(late.dispose);
    await player.play(podcastWith(), episodeWith(imageUrl: art));
    final other = Episode(
      guid: 'guid-2',
      title: 'Other',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/o.mp3')),
      imageUrl: Uri.parse('https://x.test/other.png'),
    );
    await player.play(podcastWith(), other);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(late.mediaItem.value!.title, 'Other');
    expect(late.mediaItem.value!.artUri, file);
  });

  test('without lookup the remote URL stays', () async {
    final plain = EpisodeAudioHandler(player, flush: () async {});
    addTearDown(plain.dispose);
    await player.play(podcastWith(), episodeWith());
    expect(plain.mediaItem.value!.artUri, cover);
  });
}
