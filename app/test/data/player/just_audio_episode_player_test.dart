import 'dart:async';

import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/episode_player.dart' show PlaybackState;
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/downloads/drift_download_manager.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:drift/native.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_downloader.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_local_episode_files.dart';
import '../../support/fake_playback_settings_repository.dart';

/// Controllable [AudioPlayer]: no platform channel, no audio.
class ControlledAudio implements AudioPlayer {
  final stateCtl = StreamController<PlayerState>.broadcast();
  final positionCtl = StreamController<Duration>.broadcast();
  final bufferedCtl = StreamController<Duration>.broadcast();
  final durationCtl = StreamController<Duration?>.broadcast();
  final eventCtl = StreamController<PlaybackEvent>.broadcast();
  final errorCtl = StreamController<PlayerException>.broadcast();
  final icyCtl = StreamController<IcyMetadata?>.broadcast();

  /// The sources handed to [setAudioSource] (a live HLS stream).
  final liveSources = <AudioSource>[];

  final setUrlCalls = <String>[];
  final setFilePathCalls = <String>[];
  final filePositions = <Duration?>[];
  final setFilePathCompleters = <Completer<Duration?>>[];
  Object? setFilePathError;
  final initialPositions = <Duration?>[];
  final setUrlCompleters = <Completer<Duration?>>[];
  Object? pauseError;
  Object? seekError;
  Object? playError;
  var disposed = false;

  /// When set, an answered [setUrl] is followed by data arriving (buffered
  /// far ahead of the playhead): the audio of the load has started (I28), so
  /// positions count as progress. Off: the server stays silent.
  var dataOnLoad = false;

  void deliverData() {
    bufferedCtl.add(Duration.zero);
    bufferedCtl.add(const Duration(hours: 10));
  }

  @override
  Stream<PlayerState> get playerStateStream => stateCtl.stream;
  @override
  Stream<Duration> get positionStream => positionCtl.stream;
  @override
  Stream<Duration> get bufferedPositionStream => bufferedCtl.stream;
  @override
  Stream<Duration?> get durationStream => durationCtl.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => eventCtl.stream;
  @override
  Stream<PlayerException> get errorStream => errorCtl.stream;

  @override
  Stream<IcyMetadata?> get icyMetadataStream => icyCtl.stream;

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    liveSources.add(source);
    return null;
  }

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) {
    setUrlCalls.add(url);
    initialPositions.add(initialPosition);
    final c = Completer<Duration?>();
    setUrlCompleters.add(c);
    unawaited(
      c.future.then((_) {
        if (dataOnLoad) deliverData();
      }, onError: (Object _) {}),
    );
    return c.future;
  }

  @override
  Future<Duration?> setFilePath(
    String filePath, {
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) {
    setFilePathCalls.add(filePath);
    filePositions.add(initialPosition);
    final e = setFilePathError;
    if (e != null) return Future.error(e);
    final c = Completer<Duration?>();
    setFilePathCompleters.add(c);
    return c.future;
  }

  final speeds = <double>[];
  Object? speedError;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;

  @override
  Future<void> play() async {
    playCalls++;
    final e = playError;
    if (e != null) throw e;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    final e = pauseError;
    if (e != null) throw e;
  }

  @override
  Future<void> stop() async => stopCalls++;

  final seekCalls = <Duration?>[];

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekCalls.add(position);
    final e = seekError;
    if (e != null) throw e;
  }

  /// While set, every [setSpeed] waits for its gate in [speedGates] (a
  /// deferred acknowledgement from the platform).
  bool holdSpeeds = false;
  final speedGates = <Completer<void>>[];

  @override
  Future<void> setSpeed(double speed) async {
    final e = speedError;
    if (e != null) throw e;
    speeds.add(speed);
    if (holdSpeeds) {
      final gate = Completer<void>();
      speedGates.add(gate);
      await gate.future;
    }
  }

  final volumes = <double>[];
  Object? volumeError;

  @override
  Future<void> setVolume(double volume) async {
    final e = volumeError;
    if (e != null) throw e;
    volumes.add(volume);
  }

  @override
  Future<void> dispose() async => disposed = true;

  bool get hasListeners =>
      stateCtl.hasListener ||
      positionCtl.hasListener ||
      bufferedCtl.hasListener ||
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

/// A repository whose reads wait for [release].
class GatedStates extends FakeEpisodeStateRepository {
  final gates = <Completer<void>>[];

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async {
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    return super.get(feedUrl, guid);
  }
}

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

  group('speed', () {
    test('a new player plays at 1.0', () async {
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      expect(player.state.speed, 1.0);
    });

    test('setSpeed changes the loaded episode at once', () async {
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      final seen = <double>[];
      final sub = player.states.listen((s) => seen.add(s.speed));
      addTearDown(sub.cancel);

      await player.setSpeed(1.5);
      await pumpEventQueue();
      expect(audio.speeds, [1.5]);
      expect(player.state.speed, 1.5);
      expect(seen, [1.5]);
    });

    test('is clamped to 0.5-3.0 and rounded to 0.1', () async {
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      await player.setSpeed(0.1);
      await player.setSpeed(7);
      await player.setSpeed(1.26);
      expect(audio.speeds, [0.5, 3.0, 1.3]);
      expect(player.state.speed, 1.3);
    });

    test('is kept for the next episode and set before any play', () async {
      await player.setSpeed(2.0);
      expect(audio.speeds, [2.0]);
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      expect(player.state.speed, 2.0);

      await player.setSpeed(1.2);
      unawaited(player.play(podcast, epB));
      await pumpEventQueue();
      expect(player.state.speed, 1.2);
    });

    test('a failure sets the error instead of throwing', () async {
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      audio.speedError = StateError('no speed');
      await player.setSpeed(1.5);
      expect(player.state.error, contains('no speed'));
    });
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

  test('a failed seek puts the position back (review R3-001)', () async {
    final f = player.play(podcast, epA);
    await pumpEventQueue();
    audio.setUrlCompleters.single.complete(null);
    await f;
    final before = player.state.position;
    audio.seekError = StateError('seek broke');
    await player.seek(const Duration(seconds: 90));
    expect(player.state.position, before);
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

  group('resume', () {
    late FakeEpisodeStateRepository states;
    late JustAudioEpisodePlayer resuming;

    setUp(() {
      states = FakeEpisodeStateRepository();
      resuming = JustAudioEpisodePlayer(audio: audio, states: states);
    });

    test('starts at the saved position', () async {
      states.seed(
        podcast.feedUrl,
        'A',
        const EpisodeState(position: Duration(seconds: 90)),
      );
      final f = resuming.play(podcast, epA);
      await pumpEventQueue();
      expect(audio.initialPositions, [const Duration(seconds: 90)]);
      expect(resuming.state.position, const Duration(seconds: 90));
      audio.setUrlCompleters.single.complete(null);
      await f;
      expect(audio.playCalls, 1);
    });

    test('an untouched episode starts from the beginning', () async {
      final f = resuming.play(podcast, epA);
      await pumpEventQueue();
      expect(audio.initialPositions.single ?? Duration.zero, Duration.zero);
      audio.setUrlCompleters.single.complete(null);
      await f;
    });

    test('a played episode starts from the beginning', () async {
      states.seed(
        podcast.feedUrl,
        'A',
        EpisodeState(
          position: const Duration(seconds: 90),
          played: true,
          playedAt: DateTime.utc(2026),
        ),
      );
      final f = resuming.play(podcast, epA);
      await pumpEventQueue();
      expect(audio.initialPositions.single ?? Duration.zero, Duration.zero);
      expect(resuming.state.position, Duration.zero);
      audio.setUrlCompleters.single.complete(null);
      await f;
    });

    test('a failing state read starts from the beginning', () async {
      final broken = _BrokenStates();
      final p = JustAudioEpisodePlayer(audio: audio, states: broken);
      final f = p.play(podcast, epA);
      await pumpEventQueue();
      expect(audio.initialPositions.single ?? Duration.zero, Duration.zero);
      audio.setUrlCompleters.single.complete(null);
      await f;
      expect(p.state.error, isNull);
    });

    test('a load superseded while reading neither loads nor writes', () async {
      final gated = GatedStates();
      final p = JustAudioEpisodePlayer(audio: audio, states: gated);
      final tracker = ListeningProgressTracker(p, gated);
      addTearDown(tracker.dispose);
      final a = p.play(podcast, epA);
      await pumpEventQueue();
      final b = p.play(podcast, epB);
      await pumpEventQueue();

      for (final gate in gated.gates) {
        gate.complete();
      }
      await pumpEventQueue();
      expect(audio.setUrlCalls, ['https://cdn.test/B.mp3']);
      audio.setUrlCompleters.single.complete(null);
      await Future.wait([a, b]);
      expect(audio.playCalls, 1);
      expect(gated.savePositionCalls, isEmpty);
      expect(gated.markPlayedCalls, isEmpty);
    });

    test(
      'a load superseded while loading starts nothing and writes nothing',
      () async {
        final tracked = JustAudioEpisodePlayer(audio: audio, states: states);
        final tracker = ListeningProgressTracker(tracked, states);
        addTearDown(tracker.dispose);
        final a = tracked.play(podcast, epA);
        await pumpEventQueue();
        final b = tracked.play(podcast, epB);
        await pumpEventQueue();

        audio.setUrlCompleters[0].complete(null);
        await a;
        await pumpEventQueue();
        expect(audio.playCalls, 0);
        expect(states.savePositionCalls, isEmpty);
        expect(states.markPlayedCalls, isEmpty);
        audio.setUrlCompleters[1].complete(null);
        await b;
      },
    );

    test('events of the previous source never reach an episode whose load '
        'has not started', () async {
      final gated = GatedStates();
      final p = JustAudioEpisodePlayer(audio: audio, states: gated);
      final tracker = ListeningProgressTracker(p, gated);
      addTearDown(tracker.dispose);

      final a = p.play(podcast, epA);
      await pumpEventQueue();
      gated.gates.single.complete();
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(null);
      await a;
      expect(audio.playCalls, 1);

      final pausesBefore = audio.pauseCalls;
      final b = p.play(podcast, epB);
      await pumpEventQueue();
      // B's saved state is still being read; A's source keeps talking.
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      audio.positionCtl.add(const Duration(seconds: 94));
      audio.durationCtl.add(const Duration(seconds: 100));
      audio.stateCtl.add(PlayerState(true, ProcessingState.completed));
      audio.errorCtl.add(PlayerException(5, 'A died', 0));
      await pumpEventQueue();

      expect(gated.savePositionCalls, isEmpty);
      expect(gated.markPlayedCalls, isEmpty);
      expect(p.state.episode, same(epB));
      expect(p.state.loading, isTrue);
      expect(p.state.position, Duration.zero);
      expect(p.state.completed, isFalse);
      expect(p.state.error, isNull);
      expect(
        audio.pauseCalls,
        pausesBefore + 1,
        reason: 'the previous source is paused',
      );

      gated.gates.last.complete();
      await pumpEventQueue();
      expect(audio.setUrlCalls.last, 'https://cdn.test/B.mp3');
      audio.setUrlCompleters.last.complete(null);
      await b;
      expect(audio.playCalls, 2);
      expect(p.state.episode, same(epB));
      expect(gated.markPlayedCalls, isEmpty);
    });

    test('seek updates the position and counts as a seek', () async {
      final f = resuming.play(podcast, epA);
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(null);
      await f;
      final before = resuming.state.seekCount;
      await resuming.seek(const Duration(seconds: 30));
      expect(resuming.state.position, const Duration(seconds: 30));
      expect(resuming.state.seekCount, before + 1);
    });

    test('a completed track is reported as completed', () async {
      final f = resuming.play(podcast, epA);
      await pumpEventQueue();
      audio.setUrlCompleters.single.complete(null);
      await f;
      audio.deliverData();
      await pumpEventQueue();
      audio.stateCtl.add(PlayerState(true, ProcessingState.completed));
      await pumpEventQueue();
      expect(resuming.state.completed, isTrue);
      expect(resuming.state.playing, isFalse);
    });
  });

  group('downloaded episodes (S6)', () {
    test(
      'plays the local file, from the saved position, not the URL',
      () async {
        final states = FakeEpisodeStateRepository({
          (podcast.feedUrl, 'A'): const EpisodeState(
            position: Duration(seconds: 42),
          ),
        });
        final files = FakeLocalEpisodeFiles({
          (podcast.feedUrl, 'A'): '/private/dl/a.mp3',
        });
        player = JustAudioEpisodePlayer(
          audio: audio,
          states: states,
          localFiles: files,
        );
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        expect(audio.setFilePathCalls, ['/private/dl/a.mp3']);
        expect(audio.filePositions, [const Duration(seconds: 42)]);
        expect(audio.setUrlCalls, isEmpty);
        expect(player.state.loading, isTrue);
        expect(player.state.error, isNull);

        audio.setFilePathCompleters.single.complete(const Duration(minutes: 5));
        await pumpEventQueue();
        expect(audio.playCalls, 1);
      },
    );

    group('pinning the loaded episode for the downloads', () {
      late FakeLocalEpisodeFiles files;
      setUp(() {
        files = FakeLocalEpisodeFiles();
        player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
      });

      test('a late play request cannot acquire a pin after disposal', () async {
        await player.dispose();
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        expect(files.pinCalls, isEmpty);
      });

      test('pins before it looks the file up', () async {
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        expect(files.events, ['pin:A', 'lookup:A']);
      });

      test('a different episode is pinned first, then the old one is '
          'released', () async {
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        unawaited(player.play(podcast, epB));
        await pumpEventQueue();
        expect(files.events, [
          'pin:A',
          'lookup:A',
          'pin:B',
          'unpin:A',
          'lookup:B',
        ]);
      });

      test(
        'loading the same episode again neither releases nor pins again',
        () async {
          unawaited(player.play(podcast, epA));
          await pumpEventQueue();
          unawaited(player.play(podcast, epA));
          await pumpEventQueue();
          expect(files.pinCalls.where((c) => c.$1 == 'unpin'), isEmpty);
          expect(files.pinCalls.where((c) => c.$1 == 'pin'), hasLength(1));
        },
      );

      test('unload stops the engine, empties the state and releases the pin, '
          'and a later report of the old source changes nothing', () async {
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        audio.setUrlCompleters.single.complete(const Duration(minutes: 1));
        await pumpEventQueue();
        final loadId = player.state.loadId;
        final seen = <PlaybackState>[];
        final sub = player.states.listen(seen.add);
        addTearDown(sub.cancel);

        await player.unload();
        await pumpEventQueue();

        expect(audio.stopCalls, 1);
        expect(player.state.episode, isNull);
        expect(player.state.podcast, isNull);
        expect(player.state.playing, isFalse);
        expect(player.state.loadId, greaterThan(loadId));
        expect(files.events.last, 'unpin:A');
        final emitted = seen.length;
        audio.positionCtl.add(const Duration(seconds: 5));
        audio.errorCtl.add(PlayerException(2, 'late', 0));
        await pumpEventQueue();
        expect(seen.length, emitted);
        expect(player.state.episode, isNull);
        expect(player.state.error, isNull);
      });

      test('unload with nothing loaded changes nothing', () async {
        await player.unload();
        expect(player.state, PlaybackState.idle);
        expect(files.pinCalls, isEmpty);
      });

      test('disposing releases the episode (once)', () async {
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        await player.dispose();
        expect(files.events.last, 'unpin:A');
        expect(files.pinCalls.where((c) => c.$1 == 'unpin'), hasLength(1));
      });

      test('a lookup that fails still leaves the episode pinned', () async {
        files.error = StateError('db closed');
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        expect(files.pinCalls.where((c) => c.$1 == 'pin'), hasLength(1));
        expect(files.pinCalls.where((c) => c.$1 == 'unpin'), isEmpty);
      });
    });

    test('an episode that is not downloaded streams as before', () async {
      final files = FakeLocalEpisodeFiles();
      player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      expect(files.lookups, [(podcast.feedUrl, 'A')]);
      expect(audio.setUrlCalls, ['https://cdn.test/A.mp3']);
      expect(audio.setFilePathCalls, isEmpty);
    });

    test('without a download source it streams as before', () async {
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      expect(audio.setUrlCalls, ['https://cdn.test/A.mp3']);
    });

    test('a lookup that fails streams instead', () async {
      final files = FakeLocalEpisodeFiles()..error = StateError('db closed');
      player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      expect(audio.setUrlCalls, ['https://cdn.test/A.mp3']);
      expect(player.state.error, isNull);
    });

    test('a local file that cannot be opened falls back to the URL', () async {
      final files = FakeLocalEpisodeFiles({
        (podcast.feedUrl, 'A'): '/private/dl/a.mp3',
      });
      audio.setFilePathError = PlayerException(0, 'corrupt', 0);
      player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
      unawaited(player.play(podcast, epA));
      await pumpEventQueue();
      expect(audio.setFilePathCalls, ['/private/dl/a.mp3']);
      expect(audio.setUrlCalls, ['https://cdn.test/A.mp3']);
      expect(player.state.error, isNull);
    });

    test('if the URL fails too the error shows', () async {
      final files = FakeLocalEpisodeFiles({
        (podcast.feedUrl, 'A'): '/private/dl/a.mp3',
      });
      audio.setFilePathError = PlayerException(0, 'corrupt', 0);
      player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
      final f = player.play(podcast, epA);
      await pumpEventQueue();
      audio.setUrlCompleters.single.completeError(
        PlayerException(1, 'offline', 0),
      );
      await f;
      expect(player.state.error, 'offline');
    });

    test('a newer play wins while the lookup is pending', () async {
      final files = FakeLocalEpisodeFiles({
        (podcast.feedUrl, 'A'): '/private/dl/a.mp3',
      })..gated = true;
      player = JustAudioEpisodePlayer(audio: audio, localFiles: files);
      final first = player.play(podcast, epA);
      await pumpEventQueue();
      unawaited(player.play(podcast, epB));
      await pumpEventQueue();
      files.gates[0].complete();
      files.gates[1].complete();
      await first;
      await pumpEventQueue();
      expect(audio.setFilePathCalls, isEmpty, reason: 'A is stale');
      expect(audio.setUrlCalls, ['https://cdn.test/B.mp3']);
      expect(player.state.episode, same(epB));
    });

    test(
      'a vanished file streams and marks the episode not downloaded',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final dir = await Directory.systemTemp.createTemp('player_dl');
        addTearDown(() async {
          await db.close();
          await dir.delete(recursive: true);
        });
        final downloader = FakeDownloader(dir.path);
        final manager = DriftDownloadManager(
          db,
          downloader,
          FakePlaybackSettingsRepository(),
          userAgent: 'test',
        );
        addTearDown(manager.dispose);
        await manager.start();
        await manager.enqueue(podcast, epA);
        await downloader.complete(downloader.requests.single.taskId);
        await manager.idle;
        expect(
          (await manager.get(podcast.feedUrl, 'A'))!.status,
          DownloadStatus.downloaded,
        );

        // The file is there: it plays locally.
        player = JustAudioEpisodePlayer(audio: audio, localFiles: manager);
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(audio.setFilePathCalls, hasLength(1));
        expect(audio.setUrlCalls, isEmpty);

        // The file vanishes: streaming, and the record is dropped.
        File(audio.setFilePathCalls.single).deleteSync();
        unawaited(player.play(podcast, epA));
        await pumpEventQueue();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(audio.setFilePathCalls, hasLength(1));
        expect(audio.setUrlCalls, ['https://cdn.test/A.mp3']);
        expect(await manager.get(podcast.feedUrl, 'A'), isNull);
      },
    );
  });
}

class _BrokenStates extends FakeEpisodeStateRepository {
  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async =>
      throw StateError('db down');
}
