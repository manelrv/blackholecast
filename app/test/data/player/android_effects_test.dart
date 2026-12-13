import '../../support/fake_podcast_playback_settings_repository.dart';

import 'package:blackholecast/domain/podcast_effects.dart';

import 'dart:async';

import 'package:blackholecast/data/player/android_effects.dart';
import 'package:blackholecast/data/player/just_audio_engine.dart';
import 'package:blackholecast/data/player/playback_engine.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// Android effects on the standard engine (listen-better, E8/E9): the engine
/// pushes the effects in force to just_audio (loudness enhancer, skip
/// silence) and to the vendored plugin's silence channel (levels, removed
/// time). The just_audio platform and the channel are fakes.
class _FakePlatform extends JustAudioPlatform with MockPlatformInterfaceMixin {
  final players = <_FakePlayer>[];

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final p = _FakePlayer(request, log);
    players.add(p);
    return p;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();

  /// Everything the platform and the channel received, in order.
  final log = <String>[];
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(this.init, this.log) : super(init.id);

  final InitRequest init;
  final List<String> log;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  Duration position = Duration.zero;

  /// When set, seeks never complete (a flush that is stuck).
  static Completer<void>? seekGate;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void emitConnectionLoss(Duration position) {
    _events.addError(
      PlatformException(
        code: '0',
        message: 'Source error',
        details: {
          'index': 0,
          'networkFailurePositionMs': position.inMilliseconds,
        },
      ),
    );
  }

  void _emit(ProcessingStateMessage state) => _events.add(
    PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: position,
      duration: const Duration(minutes: 10),
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ),
  );

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    position = request.initialPosition ?? Duration.zero;
    log.add('load');
    scheduleMicrotask(() => _emit(ProcessingStateMessage.ready));
    return LoadResponse(duration: const Duration(minutes: 10));
  }

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async {
    log.add('skipSilence(${request.enabled})');
    return SetSkipSilenceResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    log.add('seek(${request.position?.inMilliseconds})');
    await seekGate?.future;
    return SeekResponse();
  }

  @override
  Future<AudioEffectSetEnabledResponse> audioEffectSetEnabled(
    AudioEffectSetEnabledRequest request,
  ) async {
    log.add('${request.type}.enabled(${request.enabled})');
    return AudioEffectSetEnabledResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async =>
      SetVolumeResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest r) async =>
      SetPitchResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest r,
  ) async => SetShuffleModeResponse();

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    await _events.close();
    return DisposeResponse();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakePlatform platform;
  late InMemoryPlaybackEffects effects;
  late JustAudioAndroidEffects android;
  late JustAudioEngine engine;
  var started = false;
  late Duration skipped;
  var failChannel = false;
  Completer<void>? holdBaseline; // holds the next getSkippedSilenceUs
  const channel = MethodChannel(JustAudioAndroidEffects.silenceChannelName);

  Future<void> start([PlaybackEffects initial = PlaybackEffects.none]) async {
    started = true;
    effects = InMemoryPlaybackEffects(initial);
    android = JustAudioAndroidEffects(channel: channel);
    engine = JustAudioEngine(
      audio: android.player,
      android: android,
      effects: effects,
      flushTimeout: const Duration(milliseconds: 50),
    );
    // The initial application.
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() {
    started = false;
    platform = _FakePlatform();
    JustAudioPlatform.instance = platform;
    skipped = Duration.zero;
    failChannel = false;
    holdBaseline = null;
    _FakePlayer.seekGate = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (failChannel) throw PlatformException(code: 'boom');
          switch (call.method) {
            case 'setSkipSilenceParameters':
              final a = call.arguments as Map;
              platform.log.add(
                'params(${a['minimumSilenceDurationUs']}, '
                '${a['silenceRetentionRatio']}, '
                '${a['maxSilenceToKeepDurationUs']})',
              );
              return null;
            case 'getSkippedSilenceUs':
              final value = skipped.inMicroseconds;
              final hold = holdBaseline;
              if (hold != null) {
                holdBaseline = null;
                await hold.future;
              }
              return value;
          }
          return null;
        });
  });

  tearDown(() async {
    if (started) await engine.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('15 minute buffer applies only to streams', () async {
    await start();
    await engine.loadFile('/episode.mp3');
    final defaults = platform.players.last.init.audioLoadConfiguration;
    await engine.loadUrl('https://example.test/episode.mp3');
    final stream = platform.players.last.init.audioLoadConfiguration;
    const ahead = Duration(minutes: 15);
    expect(
      stream?.androidLoadControl?.minBufferDuration,
      const Duration(minutes: 10),
    );
    expect(stream?.androidLoadControl?.maxBufferDuration, ahead);
    expect(
      stream?.androidLoadControl?.prioritizeTimeOverSizeThresholds,
      isTrue,
    );
    expect(stream?.androidLoadControl?.targetBufferBytes, isNull);
    expect(stream?.darwinLoadControl?.preferredForwardBufferDuration, ahead);
    await engine.loadFile('/episode.mp3');
    expect(platform.players.last.init.audioLoadConfiguration, defaults);
  });

  test('native connection error carries the playhead', () async {
    await start();
    await engine.loadUrl('https://example.test/episode.mp3');
    final error = engine.errors.first;
    const stopped = Duration(milliseconds: 705392);
    platform.players.last.emitConnectionLoss(stopped);
    expect(
      await error,
      isA<PlayerException>().having(
        (e) => e.networkFailurePosition,
        'failure position',
        stopped,
      ),
    );
  });

  test('trim levels map to the iOS levels (L4/E5)', () {
    expect(SkipSilenceParameters.forLevel(TrimLevel.off), isNull);
    expect(
      SkipSilenceParameters.forLevel(TrimLevel.light),
      const SkipSilenceParameters(
        minimumSilence: Duration(milliseconds: 600),
        retentionRatio: 1,
        maxSilenceToKeep: Duration(milliseconds: 350),
      ),
    );
    expect(
      SkipSilenceParameters.forLevel(TrimLevel.medium),
      const SkipSilenceParameters(
        minimumSilence: Duration(milliseconds: 400),
        retentionRatio: 1,
        maxSilenceToKeep: Duration(milliseconds: 200),
      ),
    );
    expect(
      SkipSilenceParameters.forLevel(TrimLevel.strong),
      const SkipSilenceParameters(
        minimumSilence: Duration(milliseconds: 250),
        retentionRatio: 1,
        maxSilenceToKeep: Duration(milliseconds: 100),
      ),
    );
  });

  test('effects off: the player is built with a disabled loudness enhancer '
      'at +6 dB and nothing is skipped', () async {
    await start();
    await engine.loadFile('/a.mp3');
    final init = platform.players.single.init;
    final enhancer =
        init.androidAudioEffects.single as AndroidLoudnessEnhancerMessage;
    expect(enhancer.enabled, isFalse);
    expect(enhancer.targetGain, voiceBoostGainDb);
    expect(voiceBoostGainDb, 6.0);
    expect(platform.log, ['skipSilence(false)', 'load']);
  });

  test('effects on before the load: boost is enabled in the pipeline, '
      'the level reaches the plugin and skip silence is on, all before '
      'the source loads', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light, boost: true));
    await engine.loadFile('/a.mp3', start: const Duration(seconds: 5));
    final init = platform.players.single.init;
    expect(
      (init.androidAudioEffects.single as AndroidLoudnessEnhancerMessage)
          .enabled,
      isTrue,
    );
    expect(platform.log, [
      'params(600000, 1.0, 350000)',
      'skipSilence(true)',
      'load',
    ]);
  });

  test('boost follows the setting live, without reloading', () async {
    await start();
    await engine.loadFile('/a.mp3');
    platform.log.clear();
    await effects.setBoost(true);
    await Future<void>.delayed(Duration.zero);
    await effects.setBoost(false);
    await Future<void>.delayed(Duration.zero);
    expect(platform.log, [
      'AndroidLoudnessEnhancer.enabled(true)',
      'AndroidLoudnessEnhancer.enabled(false)',
    ]);
  });

  test('turning trim on while an episode plays sets the level, turns skip '
      'silence on and flushes the pipeline at the same position', () async {
    await start();
    await engine.loadFile('/a.mp3', start: const Duration(seconds: 7));
    await Future<void>.delayed(Duration.zero);
    platform.log.clear();
    await effects.setTrim(TrimLevel.medium);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(platform.log, [
      'params(400000, 1.0, 200000)',
      'skipSilence(true)',
      'seek(7000)',
    ]);
  });

  test('changing the level live sends the new parameters and flushes, '
      'skip silence stays on', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    await engine.loadFile('/a.mp3', start: const Duration(seconds: 7));
    await Future<void>.delayed(Duration.zero);
    platform.log.clear();
    await effects.setTrim(TrimLevel.strong);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(platform.log, ['params(250000, 1.0, 100000)', 'seek(7000)']);
  });

  test('trim off turns skip silence off without a flush', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    await engine.loadFile('/a.mp3');
    await Future<void>.delayed(Duration.zero);
    platform.log.clear();
    await effects.setTrim(TrimLevel.off);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(platform.log, ['skipSilence(false)']);
  });

  test('removed silence is reported as trimmed since the load, before the '
      'status that stops playback', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    skipped = const Duration(seconds: 40); // left over from an earlier file
    await engine.loadFile('/a.mp3');
    final events = <String>[];
    final subs = [
      engine.trimmed.listen((t) => events.add('trimmed ${t.inSeconds}')),
      engine.statuses.listen((s) => events.add('status ${s.playing}')),
    ];
    skipped = const Duration(seconds: 43);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    for (final s in subs) {
      await s.cancel();
    }
    expect(events.take(2), ['trimmed 3', 'status false']);
  });

  test('a new load starts a new count', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    await engine.loadFile('/a.mp3');
    final seen = <Duration>[];
    final sub = engine.trimmed.listen(seen.add);
    skipped = const Duration(seconds: 10);
    var status = engine.statuses.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await status.cancel();
    await engine.loadFile('/b.mp3'); // count starts at 10 s
    skipped = const Duration(seconds: 12);
    status = engine.statuses.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await status.cancel();
    await sub.cancel();
    expect(seen, const [Duration(seconds: 10), Duration(seconds: 2)]);
  });

  test(
    'with trim off nothing is read from the plugin: trimmed is silent',
    () async {
      await start();
      skipped = const Duration(seconds: 9);
      await engine.loadFile('/a.mp3');
      final seen = <Duration>[];
      final sub = engine.trimmed.listen(seen.add);
      final status = engine.statuses.listen((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await sub.cancel();
      await status.cancel();
      expect(seen, isEmpty);
    },
  );

  test('a failing plugin never stops the load', () async {
    failChannel = true;
    await start(const PlaybackEffects(trim: TrimLevel.strong, boost: true));
    final duration = await engine.loadFile('/a.mp3');
    expect(duration, const Duration(minutes: 10));
    expect(platform.log, contains('load'));
  });

  test('without Android effects the engine is the plain one', () async {
    await start(); // only so the tearDown has an engine to dispose
    final plain = JustAudioEngine(audio: AudioPlayer());
    final seen = <Duration>[];
    final sub = plain.trimmed.listen(seen.add);
    skipped = const Duration(seconds: 9);
    await plain.loadFile('/a.mp3');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await sub.cancel();
    // just_audio itself sends the initial skip silence state on activation.
    expect(platform.log, ['skipSilence(false)', 'load']);
    expect(seen, isEmpty);
    await plain.dispose();
  });

  test('turning trim off preserves the last unreported delta', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    await engine.loadFile('/a.mp3');
    final seen = <Duration>[];
    final sub = engine.trimmed.listen(seen.add);
    skipped = const Duration(seconds: 5); // nothing polled it yet
    await effects.setTrim(TrimLevel.off);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await sub.cancel();
    expect(seen, const [Duration(seconds: 5)]);
  });

  test('a late baseline from a previous load is ignored', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    skipped = const Duration(seconds: 40);
    await engine.loadFile('/a.mp3');
    final seen = <Duration>[];
    final sub = engine.trimmed.listen(seen.add);
    final gate = Completer<void>();
    holdBaseline = gate;
    final first = engine.loadFile('/b.mp3'); // baseline 40 s, held
    await Future<void>.delayed(const Duration(milliseconds: 5));
    skipped = const Duration(seconds: 100);
    final second = engine.loadFile('/c.mp3'); // baseline 100 s
    await Future<void>.delayed(const Duration(milliseconds: 5));
    gate.complete();
    await Future.wait([first, second]);
    skipped = const Duration(seconds: 103);
    final status = engine.statuses.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await status.cancel();
    await sub.cancel();
    expect(seen, const [Duration(seconds: 3)]);
  });

  test('a flush that never completes does not block later settings', () async {
    await start(const PlaybackEffects(trim: TrimLevel.light));
    await engine.loadFile('/a.mp3', start: const Duration(seconds: 7));
    await Future<void>.delayed(Duration.zero);
    platform.log.clear();
    _FakePlayer.seekGate = Completer<void>();
    await effects.setTrim(TrimLevel.strong);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(platform.log, contains('seek(7000)')); // the flush is stuck
    await effects.setBoost(true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(platform.log, contains('AndroidLoudnessEnhancer.enabled(true)'));
  });

  test('without Android effects statuses map synchronously and trimmed is '
      'empty', () async {
    await start();
    final plain = JustAudioEngine(audio: AudioPlayer());
    final seen = <EngineStatus>[];
    final sub = plain.statuses.listen(seen.add);
    // One microtask: the plain path is a plain map (an asyncMap takes more).
    await Future<void>.microtask(() {});
    expect(seen, hasLength(1));
    await sub.cancel();
    expect(await plain.trimmed.isEmpty, isTrue);
    await plain.dispose();
  });

  test(
    'podcast override changes Android gain and trim without reloading',
    () async {
      final settings = FakePodcastPlaybackSettingsRepository();
      final global = InMemoryPlaybackEffects(
        const PlaybackEffects(trim: TrimLevel.light, boost: true),
      );
      final effective = PodcastEffects(global: global, settings: settings);
      addTearDown(effective.dispose);
      final feed = Uri.parse('https://example.test/feed');
      await effective.follow(feed);
      started = true;
      android = JustAudioAndroidEffects(channel: channel);
      engine = JustAudioEngine(
        audio: android.player,
        android: android,
        effects: effective,
      );
      await engine.loadUrl('https://example.test/episode.mp3');
      expect(platform.log.where((s) => s == 'load'), hasLength(1));
      platform.log.clear();
      await settings.setVoiceBoost(feed, false);
      await settings.setTrimLevel(feed, TrimLevel.strong);
      await pumpEventQueue();
      expect(
        platform.log,
        containsAll([
          'AndroidLoudnessEnhancer.enabled(false)',
          'params(250000, 1.0, 100000)',
        ]),
      );
      expect(platform.log, isNot(contains('load')));
      platform.log.clear();
      await settings.setVoiceBoost(feed, null);
      await settings.setTrimLevel(feed, null);
      await pumpEventQueue();
      expect(
        platform.log,
        containsAll([
          'AndroidLoudnessEnhancer.enabled(true)',
          'params(600000, 1.0, 350000)',
        ]),
      );
      expect(platform.log, isNot(contains('load')));
    },
  );
}
