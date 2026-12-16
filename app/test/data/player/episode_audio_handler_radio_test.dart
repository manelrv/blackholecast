import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/browse_media_items.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/data/player/radio_browse_source.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import 'episode_audio_handler_browse_test.dart' show FakeBrowseSource, show;

/// The car's Library tab with radio (D52, S5) through the handler: sections,
/// Destacadas, playing a station, the subtitle.
class FakeRadioSource implements RadioBrowseSource {
  var favs = <RadioStation>[];
  var feat = <RadioStation>[];
  var featuredAsks = 0;
  final _changes = StreamController<void>.broadcast();

  @override
  Future<List<RadioStation>> favourites() async => favs;

  @override
  Future<List<RadioStation>> featured() async {
    featuredAsks++;
    return feat;
  }

  @override
  Stream<void> get changes => _changes.stream;

  void change() => _changes.add(null);
}

const strings = BrowseStrings(
  upNext: 'Up Next',
  continueListening: 'Continue listening',
  library: 'Library',
  lists: 'Lists',
  episodeCount: _count,
  live: 'En directo',
  stations: 'Emisoras',
  podcasts: 'Podcasts',
  featured: 'Destacadas',
  allStations: 'Todas tus emisoras',
);

String _count(int n) => '$n episodes';

RadioStation st(int n, {String? favicon}) => RadioStation(
  id: 'id-$n',
  name: 'Radio $n',
  streamUrl: 'https://live.test/$n?token=SECRET',
  favicon: favicon,
);

void main() {
  late FakeEpisodePlayer player;
  late FakeBrowseSource source;
  late FakeRadioSource radio;
  late EpisodeAudioHandler handler;
  final libraryId = browseTabId(BrowseTab.library);

  Future<void> setUpHandler({bool withRadio = true}) async {
    player = FakeEpisodePlayer();
    source = FakeBrowseSource(BrowseData(subscriptions: [show]));
    radio = FakeRadioSource();
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: source,
      radio: withRadio ? radio : null,
      browseStrings: () => strings,
      browseDebounce: Duration.zero,
    );
  }

  tearDown(() async {
    await handler.dispose();
  });

  test('Library has Emisoras (favourites, Destacadas) then Podcasts', () async {
    await setUpHandler();
    radio.favs = [st(2, favicon: 'https://live.test/2.png'), st(1)];
    final items = await handler.getChildren(libraryId);
    expect(
      [for (final i in items) i.title],
      ['Radio 2', 'Radio 1', 'Destacadas', 'Show'],
    );
    expect(
      [for (final i in items) i.extras?[groupTitleExtra]],
      ['Emisoras', 'Emisoras', 'Emisoras', 'Podcasts'],
    );
    expect(items[0].playable, isTrue);
    expect(items[0].id, 'radio:id-2');
    expect(items[0].artUri, Uri.parse('https://live.test/2.png'));
    expect(items[0].displaySubtitle, 'En directo');
    expect(items[2].playable, isFalse);
    expect(radio.featuredAsks, 0);
  });

  test('with no favourites only Destacadas is in Emisoras', () async {
    await setUpHandler();
    final items = await handler.getChildren(libraryId);
    expect([for (final i in items) i.title], ['Destacadas', 'Show']);
  });

  test(
    'with more than 5 favourites the folder lists them all and plays one',
    () async {
      await setUpHandler();
      radio.favs = [for (var i = 1; i <= 7; i++) st(i)];
      final lib = await handler.getChildren(libraryId);
      expect(lib.map((i) => i.title), contains('Todas tus emisoras'));
      final all = await handler.getChildren(browseAllStationsId);
      expect(all.length, 7);
      expect(all.every((i) => i.playable == true), isTrue);
      await handler.playFromMediaId(all.last.id);
      expect(player.stationCalls.map((s) => s.id), ['id-7']);
      expect(radio.featuredAsks, 0);
    },
  );

  test('Destacadas children are the featured stations', () async {
    await setUpHandler();
    radio.feat = [st(7), st(8)];
    final items = await handler.getChildren(browseFeaturedId);
    expect([for (final i in items) i.title], ['Radio 7', 'Radio 8']);
    expect(items.every((i) => i.playable == true), isTrue);
    expect(items.first.extras?.containsKey(groupTitleExtra) ?? false, isFalse);
  });

  test('a favourite plays live from the car', () async {
    await setUpHandler();
    radio.favs = [st(1)];
    await handler.playFromMediaId(radioMediaId('id-1'));
    expect(player.stationCalls.map((s) => s.id), ['id-1']);
    expect(player.playCalls, isEmpty);
    expect(radio.featuredAsks, 0);
  });

  test('a featured station plays live from the car', () async {
    await setUpHandler();
    radio.feat = [st(7)];
    await handler.playFromMediaId(radioMediaId('id-7'));
    expect(player.stationCalls.map((s) => s.id), ['id-7']);
  });

  test('the station that plays just resumes', () async {
    await setUpHandler();
    radio.favs = [st(1)];
    await handler.playFromMediaId(radioMediaId('id-1'));
    await player.pause();
    await handler.playFromMediaId(radioMediaId('id-1'));
    expect(player.stationCalls.length, 1);
    expect(player.resumeCalls, 1);
  });

  test('an unknown station id plays nothing', () async {
    await setUpHandler();
    await handler.playFromMediaId(radioMediaId('nope'));
    expect(player.stationCalls, isEmpty);
    expect(await handler.getMediaItem(radioMediaId('nope')), isNull);
  });

  test('getMediaItem knows a favourite station', () async {
    await setUpHandler();
    radio.favs = [st(1)];
    final item = await handler.getMediaItem(radioMediaId('id-1'));
    expect(item!.title, 'Radio 1');
    expect(item.playable, isTrue);
  });

  test('the playing station shows its ICY title as subtitle', () async {
    await setUpHandler();
    radio.favs = [st(1), st(2)];
    await handler.playFromMediaId(radioMediaId('id-1'));
    player.emit(player.state.copyWith(liveTitle: 'Artist - Song'));
    final items = await handler.getChildren(libraryId);
    expect(items[0].displaySubtitle, 'Artist - Song');
    expect(items[1].displaySubtitle, 'En directo');
  });

  test('a new ICY title tells a visited Library node to reload', () async {
    await setUpHandler();
    radio.favs = [st(1)];
    await handler.getChildren(libraryId);
    var reloads = 0;
    handler.subscribeToChildren(libraryId).listen((_) => reloads++);
    await pumpEventQueue();
    final before = reloads;
    await handler.playFromMediaId(radioMediaId('id-1'));
    player.emit(player.state.copyWith(liveTitle: 'Song'));
    await pumpEventQueue();
    expect(reloads, greaterThan(before));
  });

  test(
    'a change of favourites tells a visited Library node to reload',
    () async {
      await setUpHandler();
      await handler.getChildren(libraryId);
      var reloads = 0;
      handler.subscribeToChildren(libraryId).listen((_) => reloads++);
      await pumpEventQueue();
      final before = reloads;
      radio.favs = [st(1)];
      radio.change();
      await pumpEventQueue();
      expect(reloads, greaterThan(before));
    },
  );

  test('without a radio source Library is the podcasts, as before', () async {
    await setUpHandler(withRadio: false);
    final items = await handler.getChildren(libraryId);
    expect([for (final i in items) i.title], ['Show']);
    expect(items.single.extras?.containsKey(groupTitleExtra) ?? false, isFalse);
    expect(await handler.getChildren(browseFeaturedId), isEmpty);
    await handler.playFromMediaId(radioMediaId('id-1'));
    expect(player.stationCalls, isEmpty);
  });

  test('ICY changes while Destacadas is being asked do not delay Library '
      'nor start more lookups', () async {
    var asks = 0;
    final pending = Completer<List<RadioStation>>();
    var now = DateTime.utc(2026);
    player = FakeEpisodePlayer();
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      browse: FakeBrowseSource(BrowseData(subscriptions: [show])),
      radio: DefaultRadioBrowseSource(
        favourites: () async => [st(1)],
        featured: () => ++asks == 1 ? Future.value([st(2)]) : pending.future,
        changes: const Stream.empty(),
        now: () => now,
      ),
      browseStrings: () => strings,
      browseDebounce: Duration.zero,
    );
    addTearDown(() {
      if (!pending.isCompleted) pending.complete([]);
    });
    await player.playStation(st(1));
    await handler.getChildren(libraryId);
    await handler.getChildren(browseFeaturedId);
    var reloads = 0;
    handler.subscribeToChildren(libraryId).listen((_) => reloads++);
    handler.subscribeToChildren(browseFeaturedId);
    await pumpEventQueue();
    final before = reloads;
    now = now.add(const Duration(minutes: 15));
    for (var i = 0; i < 3; i++) {
      player.emit(player.state.copyWith(liveTitle: 'Song $i'));
      await pumpEventQueue();
    }
    expect(asks, lessThanOrEqualTo(2));
    expect(reloads, greaterThan(before));
  });

  test('the root keeps the four tabs', () async {
    await setUpHandler();
    final items = await handler.getChildren(audio.AudioService.browsableRootId);
    expect(
      [for (final i in items) i.title],
      ['Up Next', 'Continue listening', 'Library', 'Lists'],
    );
  });
}
