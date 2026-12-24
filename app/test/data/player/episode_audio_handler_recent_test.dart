import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/browse_media_items.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/last_station.dart';
import 'package:blackholecast/domain/queue_repository.dart' show QueueEntry;
import 'package:blackholecast/domain/episode_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_radio.dart' show MemoryLastStationStore;
import 'episode_audio_handler_browse_test.dart'
    show FakeBrowseSource, idOf, show;
import 'episode_audio_handler_radio_test.dart' show FakeRadioSource, st;

/// The recent root (Android 11+ playback resumption, Android Auto after a car
/// restart, I58): one playable item, the last thing played.
const _strings = BrowseStrings(
  upNext: 'Up Next',
  continueListening: 'Continue listening',
  library: 'Library',
  lists: 'Lists',
  episodeCount: _count,
  live: 'En directo',
  stations: 'Emisoras',
  featured: 'Destacadas',
);

String _count(int n) => '$n episodes';

BrowseData _started(List<String> guids) => BrowseData(
  subscriptions: [show],
  started: [
    for (final g in guids)
      StartedEpisode(EpisodeRef(show.feedUrl, g), const Duration(minutes: 2)),
  ],
);

/// A source whose loads from number [holdFrom] (1 based) wait for [release].
class GatedSource extends FakeBrowseSource {
  GatedSource(super.data, {this.holdFrom = 1});

  final int holdFrom;
  final _gate = Completer<void>();
  var _count = 0;

  void release() => _gate.complete();

  @override
  Future<BrowseData> load() async {
    if (++_count >= holdFrom) await _gate.future;
    return super.load();
  }
}

void main() {
  late FakeEpisodePlayer player;
  late FakeBrowseSource source;
  late FakeRadioSource radio;
  late MemoryLastStationStore store;
  late EpisodeAudioHandler handler;

  void setUpHandler(
    BrowseData data, {
    LastStation? last,
    FakeBrowseSource Function(BrowseData)? sourceFor,
  }) {
    player = FakeEpisodePlayer();
    source = (sourceFor ?? FakeBrowseSource.new)(data);
    radio = FakeRadioSource();
    store = MemoryLastStationStore(last);
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: source,
      radio: radio,
      lastStation: store,
      browseStrings: () => _strings,
      browseDebounce: Duration.zero,
    );
  }

  tearDown(() async {
    await handler.dispose();
  });

  Future<List<audio.MediaItem>> recent() =>
      handler.getChildren(audio.AudioService.recentRootId);

  test('nothing played: no item', () async {
    setUpHandler(BrowseData(subscriptions: [show]));
    expect(await recent(), isEmpty);
  });

  test('the last started episode is the one playable item', () async {
    setUpHandler(_started(['2', '1']));
    final items = await recent();
    expect(items, hasLength(1));
    final item = items.single;
    expect(item.id, idOf(show, '2'));
    expect(item.title, 'Title 2');
    expect(item.playable, isTrue);
    expect(item.album, 'Show');
    // The date subtitle of the other Android Auto rows (I53).
    expect(item.artist, 'Show');
    expect(item.extras![playbackStatusExtra], 1);
  });

  test('the item is the one the Continue listening tab lists first', () async {
    setUpHandler(_started(['3', '1']));
    final tab = await handler.getChildren(
      browseTabId(BrowseTab.continueListening),
    );
    expect((await recent()).single.id, tab.first.id);
  });

  test('a finished episode is not offered', () async {
    // Continue listening (D49) leaves played episodes out; so does this.
    setUpHandler(
      BrowseData(
        subscriptions: [show],
        states: {
          EpisodeRef(show.feedUrl, '1'): const EpisodeState(played: true),
        },
      ),
    );
    expect(await recent(), isEmpty);
  });

  test('the item plays and resumes through the existing path', () async {
    setUpHandler(_started(['2']));
    final item = (await recent()).single;
    await handler.playFromMediaId(item.id);
    expect(player.playCalls.single.$2.guid, '2');
  });

  group('radio', () {
    test('the last station played is the item, favourite or not', () async {
      setUpHandler(
        _started(['2']),
        last: LastStation(
          st(5, favicon: 'https://live.test/5.png'),
          DateTime(2026),
        ),
      );
      final items = await recent();
      expect(items, hasLength(1));
      expect(items.single.id, 'radio:id-5');
      expect(items.single.title, 'Radio 5');
      expect(items.single.playable, isTrue);
      expect(items.single.displaySubtitle, 'En directo');
      expect(items.single.artUri, Uri.parse('https://live.test/5.png'));
      await handler.playFromMediaId(items.single.id);
      expect(player.stationCalls.map((s) => s.id), ['id-5']);
      expect(radio.featuredAsks, 0);
    });

    test('a station with nothing else played is offered', () async {
      setUpHandler(
        BrowseData(subscriptions: [show]),
        last: LastStation(st(5), DateTime(2026)),
      );
      expect((await recent()).single.id, 'radio:id-5');
    });
  });

  group('what played in this run wins over the stored station', () {
    test('a loaded episode', () async {
      setUpHandler(_started(['2']), last: LastStation(st(5), DateTime(2026)));
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      expect((await recent()).single.id, idOf(show, '1'));
    });

    test('a playing station', () async {
      setUpHandler(_started(['2']));
      await player.playStation(st(9));
      expect((await recent()).single.id, 'radio:id-9');
    });
  });

  group('play with nothing loaded', () {
    test('resumes the recent episode', () async {
      setUpHandler(_started(['2']));
      await handler.getChildren(
        audio.AudioService.recentRootId,
      ); // the host asks first
      await handler.play();
      expect(player.playCalls.single.$2.guid, '2');
      expect(player.resumeCalls, 0);
    });

    test('resumes the recent station', () async {
      setUpHandler(
        BrowseData(subscriptions: [show]),
        last: LastStation(st(5), DateTime(2026)),
      );
      await handler.getChildren(
        audio.AudioService.recentRootId,
      ); // the host asks first
      await handler.play();
      expect(player.stationCalls.map((s) => s.id), ['id-5']);
    });

    test('does nothing when nothing was ever played', () async {
      setUpHandler(BrowseData(subscriptions: [show]));
      await handler.play();
      expect(player.playCalls, isEmpty);
      expect(player.stationCalls, isEmpty);
      expect(player.resumeCalls, 0);
    });

    test('a loaded episode just resumes', () async {
      setUpHandler(_started(['2']));
      player.emit(PlaybackState(podcast: show, episode: show.episodes[0]));
      await handler.play();
      expect(player.resumeCalls, 1);
      expect(player.playCalls, isEmpty);
    });
  });

  group('the car tree is unchanged', () {
    test('the root still has the four tabs, no recent item', () async {
      setUpHandler(_started(['2']));
      final items = await handler.getChildren(
        audio.AudioService.browsableRootId,
      );
      expect(
        [for (final i in items) i.title],
        ['Library', 'Continue listening', 'Up Next', 'Lists'],
      );
    });

    test('the recent root is never notified as changed', () async {
      setUpHandler(_started(['2']));
      final recentEvents = <Map<String, dynamic>>[];
      final upNextEvents = <Map<String, dynamic>>[];
      handler
          .subscribeToChildren(audio.AudioService.recentRootId)
          .listen(recentEvents.add);
      final upNext = browseTabId(BrowseTab.upNext);
      handler.subscribeToChildren(upNext).listen(upNextEvents.add);
      await handler.getChildren(audio.AudioService.recentRootId);
      await handler.getChildren(upNext);
      // Positive control: a change a visited node shows reaches its stream,
      // so the silence of the recent root is not a dead listener.
      source.change(
        BrowseData(
          subscriptions: [show],
          queue: [QueueEntry(podcast: show, episode: show.episodes[0])],
          started: _started(['3']).started,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(upNextEvents, isNotEmpty);
      expect(recentEvents, isEmpty);
    });
  });
}
