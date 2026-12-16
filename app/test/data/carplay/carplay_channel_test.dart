import 'dart:async';
import 'dart:ui' show Locale;

import 'package:blackholecast/data/carplay/carplay_channel.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/episode_player.dart' show PlaybackState;
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:blackholecast/data/player/browse_media_items.dart'
    show browseStringsFor;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../player/episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, strings;

const _channelName = 'blackholecast/carplay';

Episode _ep(String guid, {String? title, Uri? image}) => Episode(
  guid: guid,
  title: title ?? 'Title $guid',
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$guid.mp3?t=SECRET')),
  imageUrl: image,
  publishedAt: DateTime.utc(2026, 1, int.parse(guid)),
);

Podcast _show({Uri? cover, Uri? episodeImage}) => Podcast(
  feedUrl: Uri.parse('https://show.test/feed'),
  title: 'Show',
  imageUrl: cover,
  episodes: [
    _ep('1'),
    _ep('2', image: episodeImage),
    _ep('3'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(_channelName);
  late FakeEpisodePlayer player;
  late FakeBrowseSource source;
  late QueueAdvancer advancer;
  late EpisodeAudioHandler handler;
  late CarPlayChannel carPlay;
  late List<MethodCall> sent;
  late Podcast show;
  late FakePlaybackSettingsRepository settings;
  var carStrings = browseStringsFor(const Locale('en'));

  Future<void> setUpAll0([Podcast? podcast]) async {
    show = podcast ?? _show();
    settings = FakePlaybackSettingsRepository();
    player = FakeEpisodePlayer();
    source = FakeBrowseSource(BrowseData(subscriptions: [show]));
    advancer = QueueAdvancer(
      player: player,
      queue: FakeQueueRepository(const []),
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
    sent = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    carPlay = CarPlayChannel(
      handler,
      channel: channel,
      settings: settings,
      browseStrings: () => carStrings,
    );
  }

  /// A call from the native side, as the platform would make it.
  Future<Object?> fromNative(String method, Object? args) async {
    final reply = await messenger.handlePlatformMessage(
      _channelName,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      null,
    );
    if (reply == null) return null;
    return const StandardMethodCodec().decodeEnvelope(reply);
  }

  setUp(() async {
    carStrings = browseStringsFor(const Locale('en'));
    await setUpAll0();
  });

  tearDown(() async {
    carPlay.dispose();
    await handler.dispose();
    await advancer.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('the root returns the four tabs in the Android Auto order', () async {
    final items = await fromNative('children', {'parentId': 'root'}) as List;
    expect(
      [for (final i in items) (i as Map)['title']],
      ['Up Next', 'Continue listening', 'Library', 'Lists'],
    );
    expect(
      [for (final i in items) (i as Map)['id']],
      ['tab:up_next', 'tab:continue', 'tab:library', 'tab:lists'],
    );
    expect(items.every((i) => (i as Map)['playable'] == false), isTrue);
  });

  test('the root tabs carry their localized empty-state title', () async {
    final items = await fromNative('children', {'parentId': 'root'}) as List;
    expect(
      [for (final i in items) (i as Map)['emptyTitle']],
      [
        'The queue is empty',
        'Nothing in progress',
        'Your podcasts will appear here.',
        'You have no lists yet',
      ],
    );
  });

  test('the empty-state titles follow the language', () async {
    carStrings = browseStringsFor(const Locale('es'));
    final items = await fromNative('children', {'parentId': 'root'}) as List;
    expect(
      [for (final i in items) (i as Map)['emptyTitle']],
      [
        'La cola está vacía',
        'Nada en curso',
        'Tus podcasts aparecerán aquí.',
        'Todavía no tienes listas',
      ],
    );
  });

  test('items below the root have no emptyTitle', () async {
    final items = await fromNative('children', {
      'parentId': browsePodcastId(show.feedUrl),
    }) as List;
    expect(items.every((i) => !(i as Map).containsKey('emptyTitle')), isTrue);
  });

  test('a list node returns its items with the tree ids', () async {
    final items = await fromNative('children', {
      'parentId': browsePodcastId(show.feedUrl),
    }) as List;
    final first = items.first as Map;
    expect(
      [for (final i in items) (i as Map)['id']],
      [
        browseEpisodeId(show.feedUrl, '3'),
        browseEpisodeId(show.feedUrl, '2'),
        browseEpisodeId(show.feedUrl, '1'),
      ],
    );
    expect(first['playable'], isTrue);
    expect(first['title'], 'Title 3');
    expect(first['subtitle'], 'Show');
  });

  test('a node never lists more than the Android Auto limit', () async {
    final many = Podcast(
      feedUrl: Uri.parse('https://big.test/feed'),
      title: 'Big',
      episodes: [for (var i = 1; i <= 120; i++) _ep('$i')],
    );
    await handler.dispose();
    await advancer.dispose();
    carPlay.dispose();
    await setUpAll0(many);
    final items = await fromNative('children', {
      'parentId': browsePodcastId(many.feedUrl),
    }) as List;
    final expected = await handler.getChildren(browsePodcastId(many.feedUrl));
    expect(items.length, expected.length);
    expect(items.length, lessThanOrEqualTo(100));
  });

  test('an unknown node or bad arguments return an empty list', () async {
    expect(await fromNative('children', {'parentId': 'nope'}), isEmpty);
    expect(await fromNative('children', {'parentId': 'tab:nope'}), isEmpty);
    expect(await fromNative('children', null), isEmpty);
    expect(await fromNative('children', {'parentId': 3}), isEmpty);
  });

  test('play with a valid id plays through the handler path', () async {
    final id = browseEpisodeId(show.feedUrl, '2');
    expect(await fromNative('play', {'id': id}), true);
    expect(player.playCalls.single.$2.guid, '2');
  });

  test('play with an unknown id returns false and plays nothing', () async {
    expect(
      await fromNative('play', {'id': browseEpisodeId(show.feedUrl, 'gone')}),
      false,
    );
    expect(await fromNative('play', {'id': 'https://cdn.test/1.mp3'}), false);
    expect(await fromNative('play', null), false);
    expect(await fromNative('play', {'id': 7}), false);
    expect(player.playCalls, isEmpty);
    expect(player.resumeCalls, 0);
  });

  test('a change in a visited node sends changed once', () async {
    final parent = browsePodcastId(show.feedUrl);
    await fromNative('children', {'parentId': parent});
    final next = Podcast(
      feedUrl: show.feedUrl,
      title: 'Show',
      episodes: [
        ...show.episodes,
        _ep('4', title: 'Fresh'),
      ],
    );
    source.change(BrowseData(subscriptions: [next]));
    source.change(BrowseData(subscriptions: [next]));
    await pumpEventQueue();
    final changed = sent.where((c) => c.method == 'changed').toList();
    expect(changed, hasLength(1));
    expect(changed.single.arguments, {'parentId': parent});
  });

  test('an unvisited node or an unchanged one sends nothing', () async {
    final parent = browsePodcastId(show.feedUrl);
    source.change(BrowseData(subscriptions: [show]));
    await pumpEventQueue();
    await fromNative('children', {'parentId': parent});
    source.change(BrowseData(subscriptions: [show]));
    await pumpEventQueue();
    expect(sent.where((c) => c.method == 'changed'), isEmpty);
  });

  test('ready is sent once, after the handler answers', () async {
    await pumpEventQueue();
    final ready = sent.where((c) => c.method == 'ready').toList();
    expect(ready, hasLength(1));
    expect(ready.single.arguments, isNull);
    // What native asks right after "ready" is answered.
    final items = await fromNative('children', {'parentId': 'root'}) as List;
    expect(items, hasLength(4));
  });

  test('ready without a native side does not throw', () async {
    carPlay.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    carPlay = CarPlayChannel(handler, channel: channel);
    await pumpEventQueue();
    expect(await fromNative('children', {'parentId': 'root'}), isNotEmpty);
  });

  test('artUri is https only and never carries a file or a secret', () async {
    await handler.dispose();
    await advancer.dispose();
    carPlay.dispose();
    final withArt = Podcast(
      feedUrl: Uri.parse('https://show.test/feed'),
      title: 'Show',
      imageUrl: Uri.parse('file:///var/mobile/cover.jpg'),
      episodes: [
        _ep('1', image: Uri.parse('https://img.test/a.jpg')),
        _ep('2', image: Uri.parse('https://img.test/a.jpg?token=SECRET')),
        _ep('3', image: Uri.parse('file:///var/mobile/ep.jpg')),
        _ep('4', image: Uri.parse('http://img.test/a.jpg')),
      ],
    );
    await setUpAll0(withArt);
    final items = await fromNative('children', {
      'parentId': browsePodcastId(withArt.feedUrl),
    }) as List;
    final arts = {for (final i in items) (i as Map)['title']: i['artUri']};
    expect(arts['Title 1'], 'https://img.test/a.jpg');
    for (final t in ['Title 2', 'Title 3']) {
      expect(arts[t], isNull);
    }
    for (final a in arts.values.whereType<String>()) {
      expect(a, startsWith('https://'));
      expect(a, isNot(contains('SECRET')));
    }
  });

  group('artPath (cached cover file)', () {
    final art = Uri.parse('https://img.test/a.jpg');
    final art2 = Uri.parse('https://img.test/b.jpg');

    /// Replaces the channel with one that has [lookup], and returns the
    /// `artPath`/`artUri` of the items by title.
    Future<Map<Object?, Map>> itemsWith(
      Future<Uri?> Function(Uri remote) lookup, {
      Duration timeout = const Duration(milliseconds: 100),
    }) async {
      carPlay.dispose();
      final podcast = Podcast(
        feedUrl: Uri.parse('https://show.test/feed'),
        title: 'Show',
        episodes: [
          _ep('1', image: art),
          _ep('2', image: art2),
          _ep('3', image: Uri.parse('http://img.test/c.jpg')),
          _ep('4'),
        ],
      );
      source.data = BrowseData(subscriptions: [podcast]);
      carPlay = CarPlayChannel(
        handler,
        channel: channel,
        coverFile: lookup,
        coverLookupTimeout: timeout,
      );
      final items = await fromNative('children', {
        'parentId': browsePodcastId(podcast.feedUrl),
      }) as List;
      return {for (final i in items) (i as Map)['title']: i};
    }

    test('is the cached file of the cover, next to the artUri', () async {
      final asked = <Uri>[];
      final items = await itemsWith((remote) async {
        asked.add(remote);
        return Uri.file('/var/mobile/Containers/cache/a.jpg');
      });
      expect(
        items['Title 1']!['artPath'],
        '/var/mobile/Containers/cache/a.jpg',
      );
      expect(items['Title 1']!['artUri'], '$art');
      expect(items['Title 2']!['artPath'], isNotNull);
      // http covers are looked up too: the cached file is local, so App
      // Transport Security does not apply; their http artUri is never sent.
      final http = Uri.parse('http://img.test/c.jpg');
      expect(asked, unorderedEquals([art, art2, http]));
      expect(items['Title 3']!['artPath'], isNotNull);
      expect(items['Title 3']!.containsKey('artUri'), isFalse);
      expect(items['Title 4']!.containsKey('artPath'), isFalse);
    });

    test('is omitted for a miss, keeping the artUri', () async {
      final items = await itemsWith(
        (remote) async => remote == art ? Uri.file('/c/a.jpg') : null,
      );
      expect(items['Title 1']!['artPath'], '/c/a.jpg');
      expect(items['Title 2']!.containsKey('artPath'), isFalse);
      expect(items['Title 2']!['artUri'], '$art2');
    });

    test('is omitted when the lookup throws; the rest still answers', () async {
      final items = await itemsWith((remote) async {
        if (remote == art) throw StateError('disk');
        return Uri.file('/c/b.jpg');
      });
      expect(items['Title 1']!.containsKey('artPath'), isFalse);
      expect(items['Title 1']!['artUri'], '$art');
      expect(items['Title 2']!['artPath'], '/c/b.jpg');
    });

    test('is omitted when the lookup exceeds the timeout', () async {
      final never = Completer<Uri?>();
      final watch = Stopwatch()..start();
      final items = await itemsWith(
        (remote) => never.future,
        timeout: const Duration(milliseconds: 50),
      );
      expect(items['Title 1']!.containsKey('artPath'), isFalse);
      expect(items['Title 1']!['artUri'], '$art');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('is never sent for a URI that is not a file: URI', () async {
      final items = await itemsWith(
        (remote) async => remote == art
            ? Uri.parse('https://evil.test/a.jpg')
            : Uri.parse('content://media/a.jpg'),
      );
      expect(items['Title 1']!.containsKey('artPath'), isFalse);
      expect(items['Title 2']!.containsKey('artPath'), isFalse);
    });

    test('without a lookup no artPath is sent', () async {
      final items = await fromNative('children', {
        'parentId': browsePodcastId(show.feedUrl),
      }) as List;
      for (final i in items) {
        expect((i as Map).containsKey('artPath'), isFalse);
      }
    });
  });

  test('completion and duration are sent when known', () async {
    source.data = BrowseData(
      subscriptions: [show],
      states: {EpisodeRef(show.feedUrl, '1'): const EpisodeState(played: true)},
    );
    final items = await fromNative('children', {
      'parentId': browsePodcastId(show.feedUrl),
    }) as List;
    final one =
        items.firstWhere((i) => (i as Map)['title'] == 'Title 1') as Map;
    expect(one['completion'], 1.0);
  });

  group('playbackOptions (T9)', () {
    List<MethodCall> options() =>
        sent.where((c) => c.method == 'playbackOptions').toList();

    Map<Object?, Object?> last() => options().last.arguments as Map;

    test('sent once the channel is ready, after "ready"', () async {
      await pumpEventQueue();
      final methods = [for (final c in sent) c.method];
      expect(
        methods.indexOf('playbackOptions'),
        greaterThan(methods.indexOf('ready')),
      );
      expect(options(), hasLength(1));
      expect(last(), {
        'skipBackSeconds': defaultSkipBack,
        'skipForwardSeconds': defaultSkipForward,
        'speeds': speedPresets,
        'speed': defaultSpeed,
      });
    });

    test('sent again when a skip interval changes', () async {
      await pumpEventQueue();
      await settings.setSkipBack(30);
      await pumpEventQueue();
      expect(options(), hasLength(2));
      expect(last()['skipBackSeconds'], 30);
      await settings.setSkipForward(45);
      await pumpEventQueue();
      expect(options(), hasLength(3));
      expect(last()['skipForwardSeconds'], 45);
    });

    test('sent again when the speed changes, idle or playing', () async {
      await pumpEventQueue();
      await settings.setSpeed(1.5);
      await pumpEventQueue();
      expect(last()['speed'], 1.5);
      // Playing, the speed is the player's own (a podcast may have its own).
      player.emit(
        PlaybackState(podcast: show, episode: show.episodes[0], speed: 2.0),
      );
      await pumpEventQueue();
      expect(last()['speed'], 2.0);
      expect(options(), hasLength(3));
    });

    test('a change of anything else sends nothing', () async {
      await pumpEventQueue();
      await settings.setAutoplayQueue(false);
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      player.emit(
        PlaybackState(
          podcast: show,
          episode: show.episodes[0],
          position: const Duration(seconds: 5),
        ),
      );
      await pumpEventQueue();
      expect(options(), hasLength(1));
    });
  });

  group('cycleSpeed (T10)', () {
    Future<void> load(double speed) async {
      player.emit(
        PlaybackState(podcast: show, episode: show.episodes[0], speed: speed),
      );
      await pumpEventQueue();
    }

    Future<Object?> cycle() => fromNative('cycleSpeed', null);

    test('moves to the next preset and answers it', () async {
      await load(1.0);
      expect(await cycle(), 1.2);
      expect(player.speedCalls, [1.2]);
    });

    test('wraps around after the last preset', () async {
      await load(speedPresets.last);
      expect(await cycle(), speedPresets.first);
      expect(player.speedCalls, [speedPresets.first]);
    });

    test('a speed between presets goes up to the next one', () async {
      await load(1.3);
      expect(await cycle(), 1.5);
      expect(player.speedCalls, [1.5]);
    });

    test('idle, it cycles from the stored default speed', () async {
      await settings.setSpeed(1.5);
      await pumpEventQueue();
      expect(await cycle(), 2.0);
      expect(player.speedCalls, [2.0]);
    });

    test('playbackOptions is resent with the new speed', () async {
      await load(1.0);
      await pumpEventQueue();
      sent.clear();
      await cycle();
      await pumpEventQueue();
      final options = sent.where((c) => c.method == 'playbackOptions');
      expect(options, hasLength(1));
      expect((options.single.arguments as Map)['speed'], 1.2);
    });
  });

  test('cycleSpeed on a live station changes nothing', () async {
    const station = RadioStation(
      id: 'a',
      name: 'A',
      streamUrl: 'https://radio.test/a',
    );
    final (radio, item) = liveItemOf(station);
    player.emit(PlaybackState(podcast: radio, episode: item, station: station));
    await pumpEventQueue();
    expect(await fromNative('cycleSpeed', null), 1.0);
    expect(player.speedCalls, isEmpty);
  });

  group('nowPlayingPodcast (T9)', () {
    test('is the podcast node and title of the loaded episode', () async {
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      expect(await fromNative('nowPlayingPodcast', null), {
        'id': browsePodcastId(show.feedUrl),
        'title': 'Show',
      });
    });

    test('is null when nothing is loaded', () async {
      expect(await fromNative('nowPlayingPodcast', null), isNull);
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      player.emit(PlaybackState.idle);
      expect(await fromNative('nowPlayingPodcast', null), isNull);
    });
  });
}
