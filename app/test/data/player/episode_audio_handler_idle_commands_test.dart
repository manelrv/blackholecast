import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import 'episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, idOf, show;

const offset = Duration(seconds: 137);
final ref = EpisodeRef(show.feedUrl, '2');
final data = BrowseData(
  subscriptions: [show],
  started: [StartedEpisode(ref, offset)],
  states: {ref: const EpisodeState(position: offset)},
);

class ReadGate extends FakeBrowseSource {
  ReadGate([this.ordinal = 1]) : super(data);
  final int ordinal;
  int reads = 0;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<BrowseData> load() async {
    if (++reads == ordinal) {
      entered.complete();
      await release.future;
    }
    return super.load();
  }
}

class QueueGate extends FakeQueueRepository {
  QueueGate(super.initial);
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> remove(Podcast podcast, Episode episode) async {
    if (episode.guid == '2') {
      entered.complete();
      await release.future;
    }
    await super.remove(podcast, episode);
  }
}

class PositionGate extends FakeEpisodeStateRepository {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async {
    entered.complete();
    await release.future;
    return const EpisodeState(position: offset);
  }
}

Future<bool> reached(Completer<void> entered, Future<void> operation) async {
  await Future.any([entered.future, operation]);
  return entered.isCompleted;
}

void main() {
  late FakeEpisodePlayer player;
  late QueueAdvancer advancer;

  setUp(() {
    player = FakeEpisodePlayer();
    addTearDown(player.dispose);
  });

  EpisodeAudioHandler handler(
    FakeBrowseSource source, {
    FakeQueueRepository? queue,
  }) {
    final settings = FakePlaybackSettingsRepository(
      const PlaybackSettings(headsetButtons: HeadsetButtonsMode.episode),
    );
    final sleep = SleepTimer(player, flush: () async {});
    addTearDown(sleep.dispose);
    advancer = QueueAdvancer(
      player: player,
      queue: queue ?? FakeQueueRepository(),
      settings: settings,
      sleepTimer: sleep,
      podcasts: () => FakePodcastRepository([show]),
      states: FakeEpisodeStateRepository.new,
    );
    addTearDown(advancer.dispose);
    final h = EpisodeAudioHandler(
      player,
      flush: () async {},
      settings: settings,
      browse: source,
      queue: advancer,
    );
    addTearDown(h.dispose);
    return h;
  }

  List<String> played() => player.playCalls.map((p) => p.$2.guid).toList();

  Future<void> warm(EpisodeAudioHandler h) =>
      h.getChildren(audio.AudioService.recentRootId);

  // The redesign adds no wait to a cold Play, so the old "pending cold Play"
  // scenarios cannot arise: with the cache empty Play does nothing, with it
  // filled Play is the row tap. What stays true, and is asserted here:
  final cancel = <String, Future<void> Function(EpisodeAudioHandler)>{
    'task removal': (h) => h.onTaskRemoved(),
    'notification deletion': (h) => h.onNotificationDeleted(),
    'transport previous': (h) => h.skipToPrevious(),
    'headset previous': (h) => h.click(audio.MediaButton.previous),
    'hardware Pause via the media toggle': (h) =>
        h.click(audio.MediaButton.media),
    'Pause': (h) => h.pause(),
  };
  for (final entry in cancel.entries) {
    test('${entry.key} with nothing loaded starts nothing and consumes no '
        'queued episode', () async {
      final queue = QueueGate([(show, show.episodes[1])]);
      final h = handler(FakeBrowseSource(data), queue: queue);
      await warm(h);
      await entry.value(h);
      await pumpEventQueue();
      expect(played(), isEmpty);
      expect(queue.current.map((e) => e.episode.guid), ['2']);
      expect(queue.writes, isEmpty);
    });
  }

  test('a session queue selection plays that item', () async {
    final h = handler(FakeBrowseSource(data));
    await warm(h);
    h.queue.add([
      audio.MediaItem(id: idOf(show, '3'), title: 'Special report'),
    ]);
    await h.skipToQueueItem(0);
    expect(played(), ['3']);
  });

  test('a phone Play Now before Play wins: Play only resumes it', () async {
    final h = handler(FakeBrowseSource(data), queue: QueueGate([]));
    await warm(h);
    await advancer.playNow(show, show.episodes[2]);
    await h.play();
    expect(played(), ['3']);
    expect(player.resumeCalls, 1);
  });

  test('an older prepare cannot replace the later prepared episode', () async {
    final source = ReadGate(2);
    final h = handler(source);
    await warm(h);
    final old = h.prepareFromMediaId(idOf(show, '3'));
    await reached(source.entered, old);
    await h.prepare();
    source.release.complete();
    await old;
    await h.play();
    expect(played(), ['2']);
  });

  test('a queue-only change does not erase the paused prepared item', () async {
    final queue = FakeQueueRepository();
    final h = handler(FakeBrowseSource(data), queue: queue);
    await warm(h);
    await h.prepareFromMediaId(idOf(show, '2'));
    final prepared = h.mediaItem.value;
    expect(prepared, isNotNull);
    await queue.addLast(show, show.episodes[2]);
    await pumpEventQueue();
    expect(h.mediaItem.value, prepared);
    expect(h.playbackState.value.updatePosition, offset);
    expect(h.playbackState.value.playing, isFalse);
    expect(played(), isEmpty);
  });

  test(
    'a cold Play and a row tap behave the same when Pause follows the '
    'player start (the same race as origin/main has for a row tap)',
    () async {
      Future<(int, bool)> run(
        Future<void> Function(EpisodeAudioHandler) start,
      ) async {
        final engine = FakePlaybackEngine('standard');
        final states = PositionGate();
        final core = JustAudioEpisodePlayer(
          engine: engine,
          states: states,
          podcastSettings: FakePodcastPlaybackSettingsRepository(),
        );
        addTearDown(core.dispose);
        final h = EpisodeAudioHandler(
          core,
          flush: () async {},
          browse: FakeBrowseSource(data),
        );
        addTearDown(h.dispose);
        await warm(h);
        final pending = start(h);
        await reached(states.entered, pending);
        await h.pause();
        states.release.complete();
        await pending;
        await pumpEventQueue();
        return (engine.playCalls, core.state.playing);
      }

      final byPlay = await run((h) => h.play());
      final byTap = await run((h) => h.playFromMediaId(idOf(show, '2')));
      expect(byPlay, byTap);
    },
  );
}
