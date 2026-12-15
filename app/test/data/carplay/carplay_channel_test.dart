import 'package:blackholecast/data/carplay/carplay_channel.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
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

  Future<void> setUpAll0([Podcast? podcast]) async {
    show = podcast ?? _show();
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
    carPlay = CarPlayChannel(handler, channel: channel);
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

  setUp(setUpAll0);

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
}
