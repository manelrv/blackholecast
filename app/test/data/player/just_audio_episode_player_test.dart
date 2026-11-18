import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

/// Controllable [AudioPlayer]: no platform channel, no audio.
class ControlledAudio implements AudioPlayer {
  final stateCtl = StreamController<PlayerState>.broadcast();
  final positionCtl = StreamController<Duration>.broadcast();
  final durationCtl = StreamController<Duration?>.broadcast();
  final eventCtl = StreamController<PlaybackEvent>.broadcast();
  final errorCtl = StreamController<PlayerException>.broadcast();

  final setUrlCalls = <String>[];
  final setUrlCompleters = <Completer<Duration?>>[];
  Object? pauseError;
  Object? seekError;
  Object? playError;
  var disposed = false;

  @override
  Stream<PlayerState> get playerStateStream => stateCtl.stream;
  @override
  Stream<Duration> get positionStream => positionCtl.stream;
  @override
  Stream<Duration?> get durationStream => durationCtl.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => eventCtl.stream;
  @override
  Stream<PlayerException> get errorStream => errorCtl.stream;

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) {
    setUrlCalls.add(url);
    final c = Completer<Duration?>();
    setUrlCompleters.add(c);
    return c.future;
  }

  int playCalls = 0;

  @override
  Future<void> play() async {
    playCalls++;
    final e = playError;
    if (e != null) throw e;
  }

  @override
  Future<void> pause() async {
    final e = pauseError;
    if (e != null) throw e;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    final e = seekError;
    if (e != null) throw e;
  }

  @override
  Future<void> dispose() async => disposed = true;

  bool get hasListeners =>
      stateCtl.hasListener ||
      positionCtl.hasListener ||
      durationCtl.hasListener ||
      eventCtl.hasListener ||
      errorCtl.hasListener;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Podcast podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');

Episode episode(String id) => Episode(
  guid: id,
  title: id,
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$id.mp3')),
);

void main() {
  late ControlledAudio audio;
  late JustAudioEpisodePlayer player;
  final epA = episode('A');
  final epB = episode('B');

  setUp(() {
    audio = ControlledAudio();
    player = JustAudioEpisodePlayer(audio: audio);
  });

  test('play loads the enclosure URL and starts loading', () async {
    unawaited(player.play(podcast, epA));
    await pumpEventQueue();
    expect(audio.setUrlCalls, ['https://cdn.test/A.mp3']);
    expect(player.state.loading, isTrue);
    expect(player.state.episode, same(epA));
  });

  test('failed load sets the error and stops loading', () async {
    final f = player.play(podcast, epA);
    await pumpEventQueue();
    audio.setUrlCompleters.single.completeError(PlayerException(1, 'nope', 0));
    await f;
    expect(player.state.error, 'nope');
    expect(player.state.playing, isFalse);
    expect(player.state.loading, isFalse);
  });

  test('errorStream event after a successful load sets the error', () async {
    final f = player.play(podcast, epA);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(const Duration(minutes: 1));
    await f;
    expect(player.state.error, isNull);

    audio.errorCtl.add(PlayerException(2, 'stream died', 0));
    await pumpEventQueue();
    expect(player.state.error, 'stream died');
    expect(player.state.playing, isFalse);
    expect(player.state.loading, isFalse);
  });

  test('a stale successful load does not start playback', () async {
    final a = player.play(podcast, epA);
    await pumpEventQueue();
    final b = player.play(podcast, epB);
    await pumpEventQueue();

    audio.setUrlCompleters[0].complete(null);
    await a;
    expect(audio.playCalls, 0);
    expect(player.state.episode, same(epB));
    expect(player.state.error, isNull);

    audio.setUrlCompleters[1].complete(null);
    await b;
    expect(audio.playCalls, 1);
  });

  test('a stale load failure does not mark the latest episode', () async {
    final a = player.play(podcast, epA);
    await pumpEventQueue();
    final b = player.play(podcast, epB);
    await pumpEventQueue();

    audio.setUrlCompleters[0].completeError(PlayerException(3, 'A failed', 0));
    await a;
    expect(player.state.episode, same(epB));
    expect(player.state.error, isNull);
    expect(player.state.loading, isTrue);

    audio.setUrlCompleters[1].complete(null);
    await b;
    expect(player.state.error, isNull);
    expect(player.state.episode, same(epB));
  });

  test('pause failure sets the error instead of throwing', () async {
    final f = player.play(podcast, epA);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(null);
    await f;
    audio.pauseError = StateError('pause broke');
    await player.pause();
    expect(player.state.error, contains('pause broke'));
    expect(player.state.playing, isFalse);
  });

  test('seek failure sets the error instead of throwing', () async {
    final f = player.play(podcast, epA);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(null);
    await f;
    audio.seekError = StateError('seek broke');
    await player.seek(const Duration(seconds: 3));
    expect(player.state.error, contains('seek broke'));
  });

  test('resume failure sets the error instead of throwing', () async {
    final f = player.play(podcast, epA);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(null);
    await f;
    audio.playError = StateError('play broke');
    await player.resume();
    await pumpEventQueue();
    expect(player.state.error, contains('play broke'));
  });

  test('dispose cancels every subscription and disposes the audio', () async {
    expect(audio.hasListeners, isTrue);
    expect(audio.errorCtl.hasListener, isTrue);
    await player.dispose();
    expect(audio.hasListeners, isFalse);
    expect(audio.errorCtl.hasListener, isFalse);
    expect(audio.disposed, isTrue);
  });
}
