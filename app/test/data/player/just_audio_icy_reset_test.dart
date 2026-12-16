import 'dart:async';

import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// ICY state belongs to one load (vendored just_audio, see
/// third_party/just_audio/README.md): the first metadata of a new load is
/// always delivered, even when it equals the last one of the previous load.
/// The platform is a fake that keeps its ICY metadata across loads, like the
/// native players did before the patch, so only the Dart reset is in play.
class _FakePlatform extends JustAudioPlatform with MockPlatformInterfaceMixin {
  late _FakePlayer player;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      player = _FakePlayer(request.id);

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);

  final _events = StreamController<PlaybackEventMessage>.broadcast();
  IcyMetadataMessage? icy;

  /// Like the native players before the patch: the metadata outlives a load.
  /// Off: like the patched ones, a load starts with none.
  bool retainAcrossLoads = false;

  /// What the player showed when the platform was asked to load.
  void Function()? onLoad;
  var _state = ProcessingStateMessage.idle;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void _emit() => _events.add(
    PlaybackEventMessage(
      processingState: _state,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: null,
      icyMetadata: icy,
      currentIndex: 0,
      androidAudioSessionId: null,
    ),
  );

  void sendIcy(String? title, {String station = 'Station'}) {
    icy = IcyMetadataMessage(
      info: title == null ? null : IcyInfoMessage(title: title, url: null),
      headers: IcyHeadersMessage(
        url: null,
        genre: null,
        metadataInterval: 16000,
        bitrate: 128,
        isPublic: true,
        name: station,
      ),
    );
    _emit();
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    onLoad?.call();
    if (!retainAcrossLoads) icy = IcyMetadataMessage(info: null, headers: null);
    _state = ProcessingStateMessage.loading;
    _emit();
    _state = ProcessingStateMessage.ready;
    scheduleMicrotask(_emit);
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
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    await _events.close();
    return DisposeResponse();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePlatform platform;
  late AudioPlayer audio;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (call) async => null,
        );
    platform = _FakePlatform();
    JustAudioPlatform.instance = platform;
    audio = AudioPlayer();
  });

  tearDown(() => audio.dispose());

  String? title(IcyMetadata? m) => m?.info?.title;

  test('the same metadata after a new load is delivered again', () async {
    final seen = <IcyMetadata?>[];
    final sub = audio.icyMetadataStream.listen(seen.add);
    await audio.setUrl('https://live.test/a');
    platform.player.retainAcrossLoads = true;
    seen.clear();
    platform.player.sendIcy('Same title');
    await pumpEventQueue();
    expect(seen.map(title), ['Same title']);

    await audio.setUrl('https://live.test/b');
    // The platform sends exactly what it sent for the previous stream.
    platform.player.sendIcy('Same title');
    await pumpEventQueue();

    expect(seen.map(title).last, 'Same title');
    expect(seen.where((m) => title(m) == 'Same title').length, 2);
    // Between the two loads nothing carried over: the state was cleared.
    expect(seen.map(title), ['Same title', null, 'Same title']);
    await sub.cancel();
  });

  test('a new load clears the metadata of the previous one', () async {
    await audio.setUrl('https://live.test/a');
    platform.player.sendIcy('Station A only');
    await pumpEventQueue();
    expect(title(audio.icyMetadata), 'Station A only');

    IcyMetadata? atLoad = IcyMetadata(info: null, headers: null);
    platform.player.onLoad = () => atLoad = audio.icyMetadata;
    await audio.setUrl('https://live.test/b');
    // When the platform starts loading B, nothing of A is left for B.
    expect(atLoad, isNull);
  });

  test(
    'the engine title is cleared by a load, then B\'s title shows',
    () async {
      final engine = JustAudioEngine(audio: audio);
      final titles = <String?>[];
      await engine.loadLive('https://live.test/a');
      platform.player.sendIcy('Station A only', station: 'A');
      await pumpEventQueue();
      final sub = engine.icyTitles.listen(titles.add);
      await pumpEventQueue();
      expect(titles, ['Station A only']);
      titles.clear();

      await engine.loadLive('https://live.test/b');
      expect(titles, isNotEmpty);
      expect(
        titles,
        everyElement(isNull),
        reason: 'A\'s title does not reach B',
      );
      platform.player.sendIcy('Station A only', station: 'B');
      await pumpEventQueue();
      expect(titles.last, 'Station A only');
      expect(titles.where((t) => t != null), ['Station A only']);
      await sub.cancel();
    },
  );

  test('a load without ICY emits no extra metadata (podcasts)', () async {
    final seen = <IcyMetadata?>[];
    final sub = audio.icyMetadataStream.listen(seen.add);
    await audio.setUrl('https://pod.test/1.mp3');
    await audio.setUrl('https://pod.test/2.mp3');
    await pumpEventQueue();
    expect(seen.every((m) => m == null || title(m) == null), isTrue);
    await sub.cancel();
  });
}
