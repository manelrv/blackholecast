import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/browse_media_items.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_source.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';

const strings = BrowseStrings(
  upNext: 'Up Next',
  continueListening: 'Continue listening',
  library: 'Library',
  lists: 'Lists',
  episodeCount: _count,
);

String _count(int n) => '$n episodes';

class FakeBrowseSource implements BrowseSource {
  FakeBrowseSource(this.data);

  BrowseData data;
  var loads = 0;
  final _changes = StreamController<void>.broadcast();

  @override
  Future<BrowseData> load() async {
    loads++;
    return data;
  }

  @override
  Stream<void> get changes => _changes.stream;

  /// Whether anything listens to [changes].
  bool get watched => _changes.hasListener;

  void change(BrowseData next) {
    data = next;
    _changes.add(null);
  }
}

Episode ep(String guid, {String? title, DateTime? at}) => Episode(
  guid: guid,
  title: title ?? 'Title $guid',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3?t=SECRET')),
  publishedAt: at,
);

final show = Podcast(
  feedUrl: Uri.parse('https://show.test/feed'),
  title: 'Show',
  episodes: [
    ep('1', at: DateTime.utc(2026, 1, 1)),
    ep('2', at: DateTime.utc(2026, 1, 2)),
    ep('3', title: 'Special report', at: DateTime.utc(2026, 1, 3)),
  ],
);

String idOf(Podcast p, String guid) => browseEpisodeId(p.feedUrl, guid);

void main() {
  late FakeEpisodePlayer player;
  late FakeQueueRepository queue;
  late FakeBrowseSource source;
  late QueueAdvancer advancer;
  late EpisodeAudioHandler handler;

  Future<void> setUpHandler({
    BrowseData? data,
    List<(Podcast, Episode)> queued = const [],
  }) async {
    player = FakeEpisodePlayer();
    queue = FakeQueueRepository(queued);
    source = FakeBrowseSource(data ?? BrowseData(subscriptions: [show]));
    advancer = QueueAdvancer(
      player: player,
      queue: queue,
      settings: FakePlaybackSettingsRepository(),
      sleepTimer: SleepTimer(player, flush: () async {}),
      podcasts: FakePodcastRepository.new,
      states: FakeEpisodeStateRepository.new,
    );
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      queue: advancer,
      browse: source,
      browseStrings: () => strings,
      browseDebounce: Duration.zero,
    );
  }

  tearDown(() async {
    await handler.dispose();
    await advancer.dispose();
  });

  group('browsing', () {
    setUp(setUpHandler);

    test('the root has the four tabs as browsable items', () async {
      final items = await handler.getChildren(
        audio.AudioService.browsableRootId,
      );
      expect(
        [for (final i in items) i.title],
        ['Up Next', 'Continue listening', 'Library', 'Lists'],
      );
      expect(items.every((i) => i.playable == false), isTrue);
    });

    test('an episode item is playable with completion status extras', () async {
      source.data = BrowseData(
        subscriptions: [show],
        states: {
          EpisodeRef(show.feedUrl, '2'): const EpisodeState(
            position: Duration(minutes: 3),
          ),
          EpisodeRef(show.feedUrl, '1'): const EpisodeState(played: true),
        },
      );
      final items = await handler.getChildren(browsePodcastId(show.feedUrl));
      final byTitle = {for (final i in items) i.title: i};
      expect(byTitle['Title 2']!.playable, isTrue);
      expect(byTitle['Title 2']!.extras![playbackStatusExtra], 1);
      expect(byTitle['Special report']!.extras![playbackStatusExtra], 0);
      expect(byTitle['Title 1']!.extras![playbackStatusExtra], 2);
      expect(byTitle['Title 1']!.extras![completionPercentageExtra], 1.0);
      expect(byTitle['Title 2']!.album, 'Show');
      expect(byTitle['Title 2']!.displaySubtitle, 'Show');
    });

    test('an unknown node has no children and no item', () async {
      expect(await handler.getChildren('nope'), isEmpty);
      expect(await handler.getMediaItem('nope'), isNull);
      expect(
        await handler.getMediaItem(audio.AudioService.browsableRootId),
        isNull,
      );
    });

    test('getMediaItem returns an episode by id', () async {
      final item = await handler.getMediaItem(idOf(show, '3'));
      expect(item?.title, 'Special report');
      expect(item?.playable, isTrue);
    });

    test('the loaded episode leads Up Next', () async {
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      final items = await handler.getChildren('tab:up_next');
      expect(items.single.id, idOf(show, '1'));
    });

    test(
      'the media item of the loaded episode uses the browse id, not the URL',
      () async {
        player.emit(
          PlaybackState(
            podcast: show,
            episode: show.episodes[1],
            playing: true,
          ),
        );
        await pumpEventQueue();
        expect(handler.mediaItem.value?.id, idOf(show, '2'));
        expect(handler.mediaItem.value?.id, isNot(contains('SECRET')));
      },
    );

    test('the root extras ask for lists and offer search', () {
      expect(browseRootExtras['android.media.browse.SEARCH_SUPPORTED'], true);
      expect(
        browseRootExtras['android.media.browse.CONTENT_STYLE_SUPPORTED'],
        true,
      );
    });

    test('texts follow the language, English as the fallback', () {
      expect(browseStringsFor(const Locale('es')).library, 'Biblioteca');
      expect(browseStringsFor(const Locale('ca')).lists, 'Llistes');
      expect(browseStringsFor(const Locale('en')).upNext, 'Up Next');
      expect(browseStringsFor(const Locale('de')).upNext, 'Up Next');
      expect(
        browseStringsFor(const Locale('es')).episodeCount(2),
        '2 episodios',
      );
    });
  });

  group('playFromMediaId', () {
    setUp(setUpHandler);

    test('a token-bearing guid: opaque id, resolved by lookup', () async {
      const guid = 'https://show.test/ep/9?token=SECRET';
      final tokened = Podcast(
        feedUrl: show.feedUrl,
        title: 'Show',
        episodes: [ep(guid)],
      );
      await setUpHandler(data: BrowseData(subscriptions: [tokened]));
      final id = idOf(tokened, guid);
      expect(id, isNot(contains('SECRET')));
      expect((await handler.getMediaItem(id))?.id, id);
      final children = await handler.getChildren(browsePodcastId(show.feedUrl));
      expect([for (final c in children) c.id], [id]);
      await handler.playFromMediaId(id);
      expect(player.playCalls.single.$2.guid, guid);
    });

    test('a stale id is ignored', () async {
      final stale = idOf(show, 'gone');
      expect(await handler.getMediaItem(stale), isNull);
      await handler.playFromMediaId(stale);
      expect(player.playCalls, isEmpty);
    });

    test(
      'plays through the queue advancer: leaves the queue, no duplicate',
      () async {
        await setUpHandler(queued: [(show, show.episodes[1])]);
        await handler.playFromMediaId(idOf(show, '2'));
        expect(player.playCalls.single.$2.guid, '2');
        expect(queue.current, isEmpty);
        expect(queue.writes, ['remove']);
      },
    );

    test('the stored podcast with its episodes is what plays', () async {
      await handler.playFromMediaId(idOf(show, '3'));
      expect(player.playCalls.single.$1.episodes, hasLength(3));
    });

    test('the loaded episode resumes instead of restarting', () async {
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      await handler.playFromMediaId(idOf(show, '1'));
      expect(player.resumeCalls, 1);
      expect(player.playCalls, isEmpty);
    });

    test('a finished loaded episode starts again', () async {
      player.emit(
        PlaybackState(
          podcast: show,
          episode: show.episodes[0],
          completed: true,
        ),
      );
      await handler.playFromMediaId(idOf(show, '1'));
      expect(player.playCalls.single.$2.guid, '1');
    });

    test('a podcast id plays its first listed episode', () async {
      await handler.playFromMediaId(browsePodcastId(show.feedUrl));
      expect(player.playCalls.single.$2.guid, '3');
    });

    test('an unknown or foreign id plays nothing and does not throw', () async {
      await handler.playFromMediaId('https://cdn.test/1.mp3');
      await handler.playFromMediaId(idOf(show, 'missing'));
      await handler.playFromMediaId('tab:library');
      expect(player.playCalls, isEmpty);
    });
  });

  group('search', () {
    setUp(setUpHandler);

    test('search returns matching podcasts and episodes', () async {
      final items = await handler.search('special');
      expect([for (final i in items) i.title], ['Special report']);
      expect(items.single.playable, isTrue);
      expect(await handler.search('zzz'), isEmpty);
    });

    test('playFromSearch plays the best match', () async {
      await handler.playFromSearch('special report');
      expect(player.playCalls.single.$2.guid, '3');
    });

    test('a podcast name plays its first listed episode', () async {
      await handler.playFromSearch('show');
      expect(player.playCalls.single.$2.guid, '3');
    });

    test('no match plays nothing', () async {
      await handler.playFromSearch('nothing');
      expect(player.playCalls, isEmpty);
      expect(player.resumeCalls, 0);
    });

    test('an empty query resumes the loaded episode', () async {
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      await handler.playFromSearch('');
      expect(player.resumeCalls, 1);
    });

    test('an empty query starts Up Next when nothing is loaded', () async {
      await setUpHandler(queued: [(show, show.episodes[1])]);
      await handler.playFromSearch('  ');
      expect(player.playCalls.single.$2.guid, '2');
      expect(queue.current, isEmpty);
    });

    test('an empty query with no queue continues listening', () async {
      await setUpHandler(
        data: BrowseData(
          subscriptions: [show],
          started: [
            StartedEpisode(
              EpisodeRef(show.feedUrl, '1'),
              const Duration(minutes: 2),
            ),
          ],
        ),
      );
      await handler.playFromSearch('');
      expect(player.playCalls.single.$2.guid, '1');
    });
  });

  group('children changed', () {
    setUp(setUpHandler);

    Future<List<Map<String, dynamic>>> watch(String parent) async {
      final events = <Map<String, dynamic>>[];
      handler.subscribeToChildren(parent).listen(events.add);
      await handler.getChildren(parent);
      return events;
    }

    test('notifies a visited node when its items change', () async {
      final events = await watch('tab:up_next');
      source.change(
        BrowseData(
          subscriptions: [show],
          queue: [QueueEntry(podcast: show, episode: show.episodes[0])],
        ),
      );
      await pumpEventQueue();
      expect(events, hasLength(1));
    });

    test('does not notify when the items are the same', () async {
      final events = await watch('tab:library');
      source.change(BrowseData(subscriptions: [show]));
      await pumpEventQueue();
      expect(events, isEmpty);
    });

    test('a position save changes no listing, so it notifies nobody', () async {
      final events = await watch(browsePodcastId(show.feedUrl));
      source.change(
        BrowseData(
          subscriptions: [show],
          states: {
            EpisodeRef(show.feedUrl, '3'): const EpisodeState(
              position: Duration(seconds: 5),
            ),
          },
        ),
      );
      await pumpEventQueue();
      // The status goes from not played to partially: that is a change.
      expect(events, hasLength(1));
      source.change(
        BrowseData(
          subscriptions: [show],
          states: {
            EpisodeRef(show.feedUrl, '3'): const EpisodeState(
              position: Duration(seconds: 10),
            ),
          },
        ),
      );
      await pumpEventQueue();
      expect(events, hasLength(1));
    });

    test('only visited nodes are notified', () async {
      final up = await watch('tab:up_next');
      final lib = await watch('tab:library');
      source.change(
        BrowseData(
          subscriptions: [
            show,
            Podcast(feedUrl: Uri.parse('https://new.test/f'), title: 'New'),
          ],
        ),
      );
      await pumpEventQueue();
      expect(lib, hasLength(1));
      expect(up, isEmpty);
    });

    test('starting an episode refreshes Up Next', () async {
      final events = await watch('tab:up_next');
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      await pumpEventQueue();
      expect(events, hasLength(1));
    });

    test('a burst of changes is one notification', () async {
      await handler.dispose();
      player = FakeEpisodePlayer();
      handler = EpisodeAudioHandler(
        player,
        flush: () async {},
        browse: source,
        browseStrings: () => strings,
        browseDebounce: const Duration(milliseconds: 50),
      );
      final events = await watch('tab:library');
      final p = Podcast(feedUrl: Uri.parse('https://n.test/f'), title: 'N');
      for (var i = 0; i < 5; i++) {
        source.change(BrowseData(subscriptions: [show, p]));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(events, hasLength(1));
    });
  });

  test('without a browse source nothing is browsable', () async {
    final h = EpisodeAudioHandler(FakeEpisodePlayer(), flush: () async {});
    expect(await h.getChildren('root'), isEmpty);
    expect(await h.search('x'), isEmpty);
    await h.dispose();
  });
}
