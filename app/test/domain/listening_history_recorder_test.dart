import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/listening_history_recorder.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_episode_player.dart';
import '../support/fake_history_repository.dart';

final feed = Uri.parse('https://x.test/f');
final podcast = Podcast(feedUrl: feed, title: 'P');

Episode episode(String id, {Duration? duration}) => Episode(
  guid: id,
  title: 'Title $id',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
  duration: duration,
);

void main() {
  late FakeEpisodePlayer player;
  late FakeHistoryRepository history;
  late ListeningHistoryRecorder recorder;
  final a = episode('A');
  final b = episode('B');

  Duration s(int seconds) => Duration(seconds: seconds);

  /// Playback advances to [position] (media time), as the player reports it.
  Future<void> playTo(int seconds) async {
    player.emit(player.state.copyWith(position: s(seconds)));
    await pumpEventQueue();
  }

  /// Plays from the current position in steps of at most 5 s, as the real
  /// player reports it.
  Future<void> playFor(int seconds) async {
    var left = seconds;
    while (left > 0) {
      final step = left < 5 ? left : 5;
      await playTo(player.state.position.inSeconds + step);
      left -= step;
    }
  }

  Future<void> start(Episode e, [Duration at = Duration.zero]) async {
    await player.play(podcast, e);
    if (at > Duration.zero) {
      // As the real player: the start position arrives while loading.
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: e,
          playing: true,
          loading: true,
          position: at,
          loadId: player.state.loadId,
        ),
      );
      player.emit(player.state.copyWith(loading: false));
    }
    await pumpEventQueue();
  }

  setUp(() {
    player = FakeEpisodePlayer();
    history = FakeHistoryRepository();
    recorder = ListeningHistoryRecorder(player, history);
  });
  tearDown(() => recorder.dispose());

  test('29 s of playback records nothing', () async {
    await start(a);
    await playFor(29);
    expect(history.recorded, isEmpty);
  });

  test('30 s of playback records the episode once', () async {
    await start(a);
    await playFor(30);
    expect(history.recorded, hasLength(1));
    final (p, e, _) = history.recorded.single;
    expect(p.feedUrl, feed);
    expect(e.guid, 'A');
    // Playing on records nothing more in the same load.
    await playFor(120);
    expect(history.recorded, hasLength(1));
  });

  test('the snapshot is the episode and podcast of the load', () async {
    final withLength = episode('L', duration: s(600));
    await start(withLength);
    await playFor(30);
    final (p, e, _) = history.recorded.single;
    expect(p.title, 'P');
    expect(e.title, 'Title L');
    expect(e.duration, s(600));
  });

  test('the length the player learned is passed along', () async {
    await start(a);
    player.emit(player.state.copyWith(duration: s(900)));
    await playFor(30);
    expect(history.recorded.single.$3, s(900));
  });

  test('the last stretch before a pause counts (review R1-002)', () async {
    await start(a);
    await playFor(29);
    // One update reports both the advanced position and the pause.
    player.emit(player.state.copyWith(playing: false, position: s(31)));
    await pumpEventQueue();
    expect(history.recorded, hasLength(1));
  });

  test('time paused or loading does not count', () async {
    await start(a);
    await playFor(20);
    await player.pause();
    await pumpEventQueue();
    // Position moves while paused (a scrub preview, say): not playback.
    await playTo(500);
    await player.resume();
    await pumpEventQueue();
    // Rebuffering: the position is reported while loading.
    player.emit(player.state.copyWith(loading: true));
    await playTo(520);
    player.emit(player.state.copyWith(loading: false));
    await pumpEventQueue();
    await playFor(9);
    expect(history.recorded, isEmpty, reason: '20 + 9 = 29 s');
    await playFor(1);
    expect(history.recorded, hasLength(1));
  });

  test('seeking does not count, before or after the jump', () async {
    await start(a);
    await playFor(20);
    await player.seek(s(600));
    await pumpEventQueue();
    await playFor(9);
    expect(history.recorded, isEmpty, reason: '20 + 9 s; the jump is free');
    await playFor(1);
    expect(history.recorded, hasLength(1));
  });

  test('a seek alone, however far, records nothing', () async {
    await start(a);
    await player.seek(s(3000));
    await player.seek(s(10));
    await player.seek(s(5000));
    await pumpEventQueue();
    expect(history.recorded, isEmpty);
  });

  test('resuming counts from the resume point', () async {
    await start(a, s(1000));
    expect(history.recorded, isEmpty, reason: 'the start position is free');
    await playFor(29);
    expect(history.recorded, isEmpty);
    await playFor(1);
    expect(history.recorded, hasLength(1));
  });

  test('listening again in a new load records again', () async {
    await start(a);
    await playFor(30);
    await start(a);
    await playFor(29);
    expect(history.recorded, hasLength(1));
    await playFor(1);
    expect(history.recorded, hasLength(2));
    expect(history.current.single.guid, 'A', reason: 'still one entry');
  });

  test('another episode starts counting from zero', () async {
    await start(a);
    await playFor(25);
    await start(b);
    await playFor(25);
    expect(history.recorded, isEmpty);
    await playFor(5);
    expect(history.recorded.single.$2.guid, 'B');
  });

  test('a failing store never breaks playback or the next listen', () async {
    history.recordError = StateError('disk full');
    await start(a);
    await playFor(30);
    expect(history.recorded, isEmpty);
    history.recordError = null;
    await start(a);
    await playFor(30);
    expect(history.recorded, hasLength(1));
  });

  test('nothing loaded, or a disposed recorder, records nothing', () async {
    player.emit(PlaybackState.idle);
    await pumpEventQueue();
    await start(a);
    await recorder.dispose();
    await playFor(60);
    expect(history.recorded, isEmpty);
  });
}
