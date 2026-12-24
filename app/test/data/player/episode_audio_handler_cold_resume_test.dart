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

import 'episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, idOf, show;
import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';

const offset = Duration(seconds: 137);
final ref = EpisodeRef(show.feedUrl, '2');

BrowseData fixture(Podcast podcast) => BrowseData(
  subscriptions: [podcast],
  started: [StartedEpisode(ref, offset)],
  states: {ref: const EpisodeState(position: offset)},
);

class OneReadGate extends FakeBrowseSource {
  OneReadGate(super.data, this.ordinal);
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

class RemoveGate extends FakeQueueRepository {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> remove(Podcast podcast, Episode episode) async {
    entered.complete();
    await release.future;
    await super.remove(podcast, episode);
  }
}

void main() {
  late FakeEpisodePlayer player;
  setUp(() => player = FakeEpisodePlayer());
  tearDown(() => player.dispose());

  EpisodeAudioHandler handler(
    FakeBrowseSource source, {
    FakeQueueRepository? queue,
    Future<Uri?> Function(Uri)? cover,
  }) {
    final settings = FakePlaybackSettingsRepository(
      PlaybackSettings(
        headsetButtons: queue == null
            ? HeadsetButtonsMode.skip
            : HeadsetButtonsMode.episode,
      ),
    );
    final sleep = SleepTimer(player, flush: () async {});
    addTearDown(sleep.dispose);
    final advancer = queue == null
        ? null
        : QueueAdvancer(
            player: player,
            queue: queue,
            settings: settings,
            sleepTimer: sleep,
            podcasts: () => FakePodcastRepository([show]),
            states: FakeEpisodeStateRepository.new,
          );
    if (advancer != null) addTearDown(advancer.dispose);
    final h = EpisodeAudioHandler(
      player,
      flush: () async {},
      settings: settings,
      queue: advancer,
      browse: source,
      coverFile: cover,
    );
    addTearDown(h.dispose);
    return h;
  }

  List<String> played() => player.playCalls.map((p) => p.$2.guid).toList();

  for (final (label, start, cancel, ordinal)
      in <
        (
          String,
          Future<void> Function(EpisodeAudioHandler),
          Future<void> Function(EpisodeAudioHandler),
          int,
        )
      >[
        ('play / pause', (h) => h.play(), (h) => h.pause(), 1),
        ('play / pause at second read', (h) => h.play(), (h) => h.pause(), 2),
        ('play / stop', (h) => h.play(), (h) => h.stop(), 1),
        ('prepare / pause', (h) => h.prepare(), (h) => h.pause(), 1),
        (
          'prepare id / pause',
          (h) => h.prepareFromMediaId(idOf(show, '3')),
          (h) => h.pause(),
          1,
        ),
      ]) {
    test(label, () async {
      final source = OneReadGate(fixture(show), ordinal);
      final h = handler(source);
      final pending = start(h);
      await Future.any([source.entered.future, pending]);
      expect(played(), isEmpty);
      await cancel(h);
      source.release.complete();
      await pending;
      expect(played(), isEmpty);
      expect(player.state.playing, isFalse);
      expect(h.mediaItem.value, isNull);
    });
  }

  for (final (label, select)
      in <(String, Future<void> Function(EpisodeAudioHandler))>[
        ('media id', (h) => h.playFromMediaId(idOf(show, '3'))),
        ('search', (h) => h.playFromSearch('Special report')),
        ('skipToNext', (h) => h.skipToNext()),
        ('click next', (h) => h.click(audio.MediaButton.next)),
        ('custom Next', (h) => h.customAction(nextEpisodeActionName)),
      ]) {
    test('a later $label must win over the older cold Play', () async {
      final source = OneReadGate(fixture(show), 2);
      final h = handler(
        source,
        queue: FakeQueueRepository([(show, show.episodes[2])]),
      );
      final pending = h.play();
      await Future.any([source.entered.future, pending]);
      await select(h);
      expect(played(), ['3']);
      source.release.complete();
      await pending;
      expect(played(), ['3']);
    });
  }

  test('another Play supersedes the older gated Play', () async {
    final source = OneReadGate(fixture(show), 1);
    final h = handler(source);
    final pending = h.play();
    await Future.any([source.entered.future, pending]);
    await h.play();
    source.release.complete();
    await pending;
    if (source.entered.isCompleted) {
      expect(played(), ['2']);
      expect(player.resumeCalls, 0);
    } else {
      expect(played(), isEmpty); // Baseline has no cold Play.
    }
  });

  test('pause during queue removal must not start audio', () async {
    final queue = RemoveGate();
    final h = handler(FakeBrowseSource(fixture(show)), queue: queue);
    final pending = h.play();
    await Future.any([queue.entered.future, pending]);
    expect(played(), isEmpty);
    await h.pause();
    queue.release.complete();
    await pending;
    expect(played(), isEmpty);
    expect(player.state.playing, isFalse);
  });

  test(
    'after Prepare, pause during queue removal must not start audio',
    () async {
      final queue = RemoveGate();
      final h = handler(FakeBrowseSource(fixture(show)), queue: queue);
      await h.prepare();
      final pending = h.play();
      await Future.any([queue.entered.future, pending]);
      expect(played(), isEmpty);
      await h.pause();
      queue.release.complete();
      await pending;
      expect(played(), isEmpty);
      expect(player.state.playing, isFalse);
    },
  );

  test('prepare publishes saved offset and next Play loads it', () async {
    final engine = FakePlaybackEngine('standard');
    final states = FakeEpisodeStateRepository();
    states.seed(show.feedUrl, '2', const EpisodeState(position: offset));
    final real = JustAudioEpisodePlayer(
      engine: engine,
      states: states,
      podcastSettings: FakePodcastPlaybackSettingsRepository(),
    );
    addTearDown(real.dispose);
    final h = EpisodeAudioHandler(
      real,
      flush: () async {},
      browse: FakeBrowseSource(fixture(show)),
    );
    addTearDown(h.dispose);
    await h.prepareFromMediaId(idOf(show, '2'));
    expect(h.mediaItem.value?.id, idOf(show, '2'));
    expect(h.playbackState.value.updatePosition, offset);
    expect(h.playbackState.value.playing, isFalse);
    expect(engine.loads, isEmpty);
    await h.play();
    expect(engine.loads.single.$3, offset);
    expect(engine.playCalls, 1);
  });

  test(
    'prepare publishes the item, so its artwork is looked up as usual',
    () async {
      final p = Podcast(
        feedUrl: show.feedUrl,
        title: show.title,
        episodes: show.episodes,
        imageUrl: Uri.parse('https://show.test/art'),
      );
      final fetched = <Uri>[];
      final h = handler(
        FakeBrowseSource(fixture(p)),
        cover: (uri) async {
          fetched.add(uri);
          return null;
        },
      );
      await h.prepare();
      await pumpEventQueue();
      // Accepted: the session shows the cover, and a cache miss may fetch it.
      expect(fetched, [Uri.parse('https://show.test/art')]);
    },
  );

  test(
    'all three MediaButtons preserve baseline transport behaviour',
    () async {
      final h = handler(FakeBrowseSource(fixture(show)));
      for (final button in audio.MediaButton.values) {
        await h.click(button);
      }
      expect(played(), isEmpty);
      expect(player.pauseCalls, 0);
      expect(player.resumeCalls, 0);
      expect(player.seekCalls, isEmpty);
      await player.play(show, show.episodes[1]);
      await player.seek(const Duration(seconds: 40));
      await pumpEventQueue();
      await h.click(audio.MediaButton.next);
      await h.click(audio.MediaButton.previous);
      expect(player.seekCalls, [40, 70, 55].map((s) => Duration(seconds: s)));
      await h.click();
      expect(player.state.playing, isFalse);
      await pumpEventQueue();
      await h.click();
      expect(player.state.playing, isTrue);
      expect(player.pauseCalls, 1);
      expect(player.resumeCalls, 1);
    },
  );
}
