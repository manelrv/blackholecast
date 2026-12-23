import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/recent_errors.dart';
import 'package:blackholecast/domain/local_files.dart' show localFilesFeedUrl;
import 'package:blackholecast/domain/radio_station.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_recent_error_store.dart';
import '../../support/local_file_samples.dart';
import 'just_audio_episode_player_test.dart'
    show ControlledAudio, podcast, episode;

/// The player records each new error it publishes as a type name and a code
/// (S15): never the message, which can hold a URL.
void main() {
  const station = RadioStation(
    id: 'a',
    name: 'A',
    streamUrl: 'https://radio.test/a',
  );
  late ControlledAudio audio;
  late FakeRecentErrorStore store;
  late JustAudioEpisodePlayer player;

  setUp(() {
    audio = ControlledAudio();
    store = FakeRecentErrorStore();
    player = JustAudioEpisodePlayer(audio: audio, recentErrors: store);
    addTearDown(player.dispose);
  });

  Future<void> loadFails(Object error, [String id = 'A']) async {
    final f = player.play(podcast, episode(id));
    await pumpEventQueue();
    audio.setUrlCompleters.last.completeError(error);
    await f;
  }

  test('a PlayerException records its code and never its message', () async {
    await loadFails(
      PlayerException(7, 'Unable to open https://x.test/a.mp3?token=s3', 0),
    );
    expect(player.state.error, isNotNull);
    expect(store.lines, ['player PlayerException 7']);
    expect(store.entries.single.toString(), isNot(contains('x.test')));
    expect(store.entries.single.toString(), isNot(contains('token')));
  });

  test('any other error records its type name only', () async {
    await loadFails(const FormatException('http://x.test/feed.xml'));
    expect(store.lines, ['player FormatException']);
  });

  test('state copies of a shown error do not record it again', () async {
    await loadFails(PlayerException(7, 'nope', 0));
    audio.positionCtl.add(const Duration(seconds: 3));
    audio.durationCtl.add(const Duration(minutes: 1));
    await pumpEventQueue();
    await player.setSpeed(1.5);
    expect(store.lines, ['player PlayerException 7']);
  });

  test('the same error reported again while it shows is one event', () async {
    final f = player.play(podcast, episode('A'));
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(const Duration(minutes: 1));
    await f;
    audio.errorCtl.add(PlayerException(2, 'stream died', 0));
    await pumpEventQueue();
    audio.errorCtl.add(PlayerException(2, 'stream died again', 0));
    await pumpEventQueue();
    expect(store.lines, ['player PlayerException 2']);
  });

  test('an error after the previous one cleared is a new event, a different '
      'error while one shows is recorded too', () async {
    await loadFails(PlayerException(7, 'nope', 0));
    await loadFails(PlayerException(7, 'again', 0), 'B');
    expect(player.state.error, 'again');
    expect(store.lines, [
      'player PlayerException 7',
      'player PlayerException 7',
    ]);
    audio.speedError = StateError('no speed');
    await player.setSpeed(1.5);
    expect(store.lines.last, 'player StateError');
    expect(store.lines, hasLength(3));
  });

  test('a start timeout records AudioStartTimeout', () {
    fakeAsync((t) {
      final p = JustAudioEpisodePlayer(audio: audio, recentErrors: store);
      p.play(podcast, episode('A'));
      t.elapse(const Duration(seconds: 29));
      expect(store.lines, isEmpty);
      t.elapse(const Duration(seconds: 1));
      expect(store.lines, ['player AudioStartTimeout']);
      t.elapse(const Duration(seconds: 60));
      expect(store.lines, hasLength(1));
    });
  });

  test('a connection lost after audio started records AudioConnectionLost, '
      'once', () async {
    audio.dataOnLoad = true;
    final f = player.play(podcast, episode('A'));
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(const Duration(minutes: 30));
    await f;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.positionCtl.add(const Duration(seconds: 2));
    await pumpEventQueue();
    audio.errorCtl.add(
      PlayerException(
        0,
        'Source error https://x.test/a.mp3',
        0,
        networkFailurePosition: const Duration(minutes: 3),
      ),
    );
    await pumpEventQueue();
    expect(store.lines, ['player AudioConnectionLost']);
  });

  test('a file the deletion is taking records LocalFileUnavailable', () async {
    final sample = localFileOf('f1');
    final files = FakeLocalEpisodeFiles({
      (localFilesFeedUrl, 'f1'): '/files/f1.mp3',
    })..refusePin.add('f1');
    final p = JustAudioEpisodePlayer(
      engine: FakePlaybackEngine('standard'),
      localFiles: files,
      recentErrors: store,
    );
    addTearDown(p.dispose);
    await p.play(sample.podcast, sample.episode);
    await pumpEventQueue();
    expect(store.lines, ['player LocalFileUnavailable']);
  });

  group('live radio', () {
    test('a stream that never connects records its error once the '
        'reconnects are used up, not before', () async {
      final e = FakePlaybackEngine('radio')
        ..loadLiveError = PlayerException(3, 'bad https://r.test/a', 0);
      final p = JustAudioEpisodePlayer(
        engine: e,
        liveDelays: [Duration.zero],
        recentErrors: store,
      );
      addTearDown(p.dispose);
      await p.playStation(station);
      await FakePlaybackEngine.pumpMicrotasks();
      await FakePlaybackEngine.pumpMicrotasks();
      expect(p.state.error, isNotNull);
      expect(store.lines, ['player PlayerException 3']);
    });

    test('a network failure on a stream is AudioConnectionLost', () async {
      final e = FakePlaybackEngine('radio')
        ..loadLiveError = PlayerException(
          0,
          'lost',
          0,
          networkFailurePosition: Duration.zero,
        );
      final p = JustAudioEpisodePlayer(
        engine: e,
        liveDelays: const [],
        recentErrors: store,
      );
      addTearDown(p.dispose);
      await p.playStation(station);
      await FakePlaybackEngine.pumpMicrotasks();
      expect(store.lines, ['player AudioConnectionLost']);
    });
  });

  for (final broken in <RecentErrorStore>[
    _ThrowingStore(),
    _RejectingStore(),
  ]) {
    test('a recorder that fails (${broken.runtimeType}) does not stop the '
        'error being published', () async {
      final p = JustAudioEpisodePlayer(audio: audio, recentErrors: broken);
      addTearDown(p.dispose);
      final f = p.play(podcast, episode('A'));
      await pumpEventQueue();
      audio.setUrlCompleters.last.completeError(PlayerException(1, 'nope', 0));
      await f;
      await pumpEventQueue();
      expect(p.state.error, 'nope');
      expect(p.state.loading, isFalse);
    });
  }

  test('a player without a store still publishes the error', () async {
    final p = JustAudioEpisodePlayer(audio: audio);
    addTearDown(p.dispose);
    final f = p.play(podcast, episode('A'));
    await pumpEventQueue();
    audio.setUrlCompleters.last.completeError(PlayerException(1, 'nope', 0));
    await f;
    expect(p.state.error, 'nope');
  });
}

class _ThrowingStore extends FakeRecentErrorStore {
  @override
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  }) => throw StateError('store broken');
}

class _RejectingStore extends FakeRecentErrorStore {
  @override
  Future<void> record({
    required ErrorSource source,
    required String kind,
    String? code,
  }) async => throw StateError('store rejected');
}
