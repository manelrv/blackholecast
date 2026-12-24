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

class CountingSource extends FakeBrowseSource {
  CountingSource(super.data);
  var reads = 0;

  @override
  Future<BrowseData> load() {
    reads++;
    return super.load();
  }
}

/// Playback resumption (I58) is built on a synchronous cache of the recent
/// item, so `play()` with nothing loaded is exactly the call a row tap makes
/// and adds no wait of its own.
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
      browseDebounce: Duration.zero,
    );
    addTearDown(h.dispose);
    return h;
  }

  Future<void> warm(EpisodeAudioHandler h) =>
      h.getChildren(audio.AudioService.recentRootId);

  List<String> played() => player.playCalls.map((p) => p.$2.guid).toList();

  group('play with nothing loaded', () {
    test(
      'with the cache filled it hands over at once, no wait of its own',
      () async {
        final source = CountingSource(fixture(show));
        final h = handler(source);
        await warm(h);
        final before = source.reads;
        final pending = h.play();
        // The row-tap path already asked for its tree before play() returned.
        expect(source.reads, before + 1);
        await pending;
        expect(played(), ['2']);
      },
    );

    test('with the cache empty it reads nothing and does nothing '
        '(the host never asked the recent root)', () async {
      final source = CountingSource(fixture(show));
      final h = handler(source);
      await h.play();
      expect(source.reads, 0);
      expect(played(), isEmpty);
      expect(player.stationCalls, isEmpty);
    });

    test(
      'with something loaded it resumes, whatever the cache holds',
      () async {
        final h = handler(CountingSource(fixture(show)));
        await warm(h);
        await player.play(show, show.episodes[2]);
        await h.play();
        expect(player.resumeCalls, 1);
        expect(played(), ['3']);
      },
    );

    test(
      'a phone Play Now before it wins: the loaded episode resumes',
      () async {
        final queue = FakeQueueRepository();
        final h = handler(CountingSource(fixture(show)), queue: queue);
        await warm(h);
        await player.play(show, show.episodes[2]);
        await h.play();
        expect(played(), ['3']);
        expect(player.resumeCalls, 1);
      },
    );

    test('an empty recent answer clears the cache', () async {
      final source = CountingSource(fixture(show));
      final h = handler(source);
      await warm(h);
      source.data = BrowseData(subscriptions: [show]);
      await warm(h);
      await h.play();
      expect(played(), isEmpty);
    });

    test('the cache follows the browse data the car loads', () async {
      final source = CountingSource(fixture(show));
      final h = handler(source);
      await warm(h);
      // The car browses a node: the handler now watches the data.
      final tab = browseTabId(BrowseTab.continueListening);
      h.subscribeToChildren(tab).listen((_) {});
      await h.getChildren(tab);
      final other = EpisodeRef(show.feedUrl, '3');
      source.change(
        BrowseData(
          subscriptions: [show],
          started: [StartedEpisode(other, offset)],
          states: {other: const EpisodeState(position: offset)},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await h.play();
      expect(played(), ['3']);
    });
  });

  group('the media button and other commands with nothing loaded', () {
    for (final (label, command)
        in <(String, Future<void> Function(EpisodeAudioHandler))>[
          ('the media toggle (a hardware Pause key too)', (h) => h.click()),
          ('headset previous', (h) => h.click(audio.MediaButton.previous)),
          ('headset next', (h) => h.click(audio.MediaButton.next)),
          ('skipToPrevious', (h) => h.skipToPrevious()),
          ('task removal', (h) => h.onTaskRemoved()),
          ('notification deletion', (h) => h.onNotificationDeleted()),
          ('pause', (h) => h.pause()),
        ]) {
      test('$label starts nothing even with the cache filled', () async {
        final h = handler(
          CountingSource(fixture(show)),
          queue: FakeQueueRepository(),
        );
        await warm(h);
        await command(h);
        await pumpEventQueue();
        expect(played(), isEmpty);
        expect(player.stationCalls, isEmpty);
      });
    }

    test('a session queue selection plays that item', () async {
      final h = handler(CountingSource(fixture(show)));
      await warm(h);
      h.queue.add([audio.MediaItem(id: idOf(show, '3'), title: 'Special')]);
      await h.skipToQueueItem(0);
      expect(played(), ['3']);
    });
  });

  group('prepare', () {
    test('prepare() with the cache empty shows nothing', () async {
      final h = handler(CountingSource(fixture(show)));
      await h.prepare();
      expect(h.mediaItem.value, isNull);
    });

    test('prepare() shows the cached item paused at once', () async {
      final h = handler(CountingSource(fixture(show)));
      await warm(h);
      unawaited(h.prepare());
      expect(h.mediaItem.value?.id, idOf(show, '2'));
      expect(h.playbackState.value.playing, isFalse);
      expect(h.playbackState.value.updatePosition, offset);
      expect(played(), isEmpty);
    });

    test('Play after prepareFromMediaId starts what was prepared', () async {
      final h = handler(CountingSource(fixture(show)));
      await warm(h);
      await h.prepareFromMediaId(idOf(show, '3'));
      expect(h.mediaItem.value?.id, idOf(show, '3'));
      await h.play();
      expect(played(), ['3']);
    });

    test('the latest prepare wins over an older one still resolving', () async {
      final source = OneReadGate(fixture(show), 2);
      final h = handler(source);
      await warm(h); // read 1
      final old = h.prepareFromMediaId(idOf(show, '3')); // read 2, held
      await Future.any([source.entered.future, old]);
      await h.prepare(); // the cached item, at once
      expect(h.mediaItem.value?.id, idOf(show, '2'));
      source.release.complete();
      await old;
      expect(h.mediaItem.value?.id, idOf(show, '2'));
      await h.play();
      expect(played(), ['2']);
    });

    test('a queue-only change does not erase the prepared item', () async {
      final queue = FakeQueueRepository();
      final h = handler(CountingSource(fixture(show)), queue: queue);
      await warm(h);
      await h.prepare();
      final prepared = h.mediaItem.value;
      expect(prepared, isNotNull);
      await queue.addLast(show, show.episodes[2]);
      await pumpEventQueue();
      expect(h.mediaItem.value, prepared);
      expect(h.playbackState.value.updatePosition, offset);
      expect(h.playbackState.value.playing, isFalse);
      expect(played(), isEmpty);
    });

    test('with an episode loaded prepare changes nothing', () async {
      final h = handler(CountingSource(fixture(show)));
      await warm(h);
      await player.play(show, show.episodes[2]);
      await pumpEventQueue();
      final before = h.mediaItem.value;
      await h.prepare();
      expect(h.mediaItem.value, before);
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
          CountingSource(fixture(p)),
          cover: (uri) async {
            fetched.add(uri);
            return null;
          },
        );
        await warm(h);
        await h.prepare();
        await pumpEventQueue();
        // Accepted: the session shows the cover, and a cache miss may fetch it.
        expect(fetched, [Uri.parse('https://show.test/art')]);
      },
    );

    test(
      'prepare publishes the saved offset and the next Play loads it',
      () async {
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
          browse: CountingSource(fixture(show)),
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
      },
    );
  });

  test('the media button keeps its baseline transport behaviour', () async {
    final h = handler(CountingSource(fixture(show)));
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
  });
}
