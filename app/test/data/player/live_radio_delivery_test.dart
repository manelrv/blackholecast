import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/stream_resolver.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

const a = RadioStation(id: 'a', name: 'A', streamUrl: 'https://radio.test/a');
const b = RadioStation(id: 'b', name: 'B', streamUrl: 'https://radio.test/b');

class WirePlatform extends JustAudioPlatform {
  IcyMetadataMessage? next;
  @override
  Future<AudioPlayerPlatform> init(InitRequest r) async =>
      WirePlayer(r.id, this);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();
}

class WirePlayer extends AudioPlayerPlatform {
  WirePlayer(super.id, this.platform);
  final WirePlatform platform;
  final events = StreamController<PlaybackEventMessage>.broadcast(sync: true);
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => events.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updateTime: DateTime.now(),
        updatePosition: Duration.zero,
        bufferedPosition: Duration.zero,
        duration: null,
        icyMetadata: platform.next,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
    return LoadResponse(duration: null);
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async =>
      SetSpeedResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest r,
  ) async => SetShuffleModeResponse();
  @override
  Future<PlayResponse> play(PlayRequest r) async => PlayResponse();
  @override
  Future<PauseResponse> pause(PauseRequest r) async => PauseResponse();
}

class LateHeaders extends http.BaseClient {
  final headers = Completer<http.StreamedResponse>();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) => headers.future;
}

IcyMetadataMessage metadata(String? title, String name) => IcyMetadataMessage(
  info: title == null ? null : IcyInfoMessage(title: title, url: null),
  headers: IcyHeadersMessage(
    name: name,
    bitrate: null,
    genre: null,
    metadataInterval: null,
    url: null,
    isPublic: null,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WirePlatform platform;
  late JustAudioEpisodePlayer player;
  void preparePlayer() {
    final saved = JustAudioPlatform.instance;
    JustAudioPlatform.instance = platform = WirePlatform();
    player = JustAudioEpisodePlayer(
      audio: AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
        handleAudioSessionActivation: false,
        useProxyForRequestHeaders: false,
      ),
    );
    addTearDown(() async {
      await player.dispose();
      JustAudioPlatform.instance = saved;
    });
  }

  Future<void> start(
    RadioStation station,
    String? title,
    String headers,
  ) async {
    platform.next = metadata(title, headers);
    await player.playStation(station);
    await Future<void>.delayed(Duration.zero);
    expect(player.state.error, isNull);
  }

  test('first title at the earliest platform load callback is shown', () async {
    preparePlayer();
    await start(a, 'Early title', 'A');
    expect(player.state.liveTitle, 'Early title');
  });

  test('a fresh same-named title with B headers is shown', () async {
    preparePlayer();
    await start(a, 'News', 'A');
    expect(player.state.liveTitle, 'News');
    await start(b, 'News', 'B');
    expect(player.state.liveTitle, 'News');
  });

  test(
    'B headers alone after the native reset do not publish A title',
    () async {
      preparePlayer();
      await start(a, 'Station A only', 'A');
      expect(player.state.liveTitle, 'Station A only');
      // Models the patched native contract: new headers, no old icyInfo.
      await start(b, null, 'B');
      expect(player.state.liveTitle, isNull);
    },
  );

  test(
    'late headers cancel the body and leave no resolver timers',
    () => fakeAsync((clock) {
      final client = LateHeaders();
      final resolver = StreamResolver(createClient: () => client);
      var cancellations = 0;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancellations++;
        },
      );
      Object? error;
      unawaited(
        resolver
            .resolve('https://radio.test/list.m3u')
            .then<void>(
              (_) {},
              onError: (Object issue) {
                error = issue;
              },
            ),
      );
      clock.elapse(const Duration(seconds: 10));
      expect(error, isA<TimeoutException>());
      client.headers.complete(http.StreamedResponse(body.stream, 200));
      clock.flushMicrotasks();
      expect(body.hasListener, isFalse);
      expect(cancellations, 1);
      expect(clock.nonPeriodicTimerCount + clock.periodicTimerCount, 0);
      unawaited(body.close());
      resolver.dispose();
    }),
  );
  test('a fresh identical ICY payload from a second load is visible', () async {
    final saved = JustAudioPlatform.instance;
    final platform = WirePlatform();
    JustAudioPlatform.instance = platform;
    final player = JustAudioEpisodePlayer(
      audio: AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
        handleAudioSessionActivation: false,
        useProxyForRequestHeaders: false,
      ),
    );
    addTearDown(() async {
      await player.dispose();
      JustAudioPlatform.instance = saved;
    });
    platform.next = metadata('News', 'Shared programme');
    await player.playStation(a);
    await Future<void>.delayed(Duration.zero);
    expect(player.state.liveTitle, 'News');
    platform.next = metadata('News', 'Shared programme');
    await player.playStation(b);
    await Future<void>.delayed(Duration.zero);
    expect(player.state.error, isNull);
    expect(player.state.liveTitle, 'News');
  });
}
