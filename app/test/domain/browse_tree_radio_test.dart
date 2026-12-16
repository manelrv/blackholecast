import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/radio_station.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Library tab of the car with radio on (D52, S5): "Emisoras" (favourite
/// stations, then "Destacadas") above "Podcasts".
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

RadioStation station(int n, {String? favicon}) => RadioStation(
  id: 'id-$n',
  name: 'Radio $n',
  streamUrl: 'https://live.test/$n?token=SECRET',
  favicon: favicon,
);

final show = Podcast(
  feedUrl: Uri.parse('https://show.test/feed'),
  title: 'Show',
  episodes: [
    Episode(
      guid: '1',
      title: 'One',
      enclosure: Enclosure(url: Uri.parse('https://cdn.test/1.mp3')),
    ),
  ],
);

BrowseTree tree({
  bool radio = true,
  List<RadioStation> stations = const [],
  List<RadioStation> featured = const [],
  List<Podcast>? podcasts,
  RadioStation? playing,
  String? liveTitle,
}) => BrowseTree(
  BrowseData(
    subscriptions: podcasts ?? [show],
    radio: radio,
    stations: stations,
    featured: featured,
    playingStation: playing,
    liveTitle: liveTitle,
  ),
  strings,
);

void main() {
  final library = browseTabId(BrowseTab.library);

  test(
    'Library lists Emisoras (favourites in order, Destacadas) then Podcasts',
    () {
      final items = tree(stations: [station(2), station(1)]).children(library)!;
      expect(
        [for (final i in items) i.title],
        ['Radio 2', 'Radio 1', 'Destacadas', 'Show'],
      );
      expect(
        [for (final i in items) i.group],
        ['Emisoras', 'Emisoras', 'Emisoras', 'Podcasts'],
      );
      expect(items[2].id, browseFeaturedId);
      expect(items[2].playable, isFalse);
      expect(items[0].playable, isTrue);
      expect(items[0].id, radioMediaId('id-2'));
    },
  );

  test('with no favourites only Destacadas appears in Emisoras', () {
    final items = tree().children(library)!;
    expect([for (final i in items) i.title], ['Destacadas', 'Show']);
    expect(items.first.group, 'Emisoras');
  });

  test('Library without radio is exactly the podcasts, with no group', () {
    final items = tree(radio: false, stations: [station(1)]).children(library)!;
    expect([for (final i in items) i.title], ['Show']);
    expect(items.single.group, isNull);
    expect(items.single.id, browsePodcastId(show.feedUrl));
    expect(items.single.subtitle, '1 episodes');
  });

  List<RadioStation> favs(int n) => [for (var i = 0; i < n; i++) station(i)];

  test('up to 5 favourites are inline and there is no folder', () {
    final items = tree(stations: favs(5)).children(library)!;
    expect(
      [for (final i in items) i.title],
      [
        'Radio 0',
        'Radio 1',
        'Radio 2',
        'Radio 3',
        'Radio 4',
        'Destacadas',
        'Show',
      ],
    );
    expect(items.any((i) => i.id == browseAllStationsId), isFalse);
  });

  test(
    'more than 5 favourites: 5 inline, the folder, Destacadas, Podcasts',
    () {
      final items = tree(stations: favs(6)).children(library)!;
      expect(
        [for (final i in items) i.title],
        [
          'Radio 0',
          'Radio 1',
          'Radio 2',
          'Radio 3',
          'Radio 4',
          'Todas tus emisoras',
          'Destacadas',
          'Show',
        ],
      );
      final folder = items[5];
      expect(folder.id, browseAllStationsId);
      expect(folder.playable, isFalse);
      expect(folder.group, 'Emisoras');
      expect(items[6].id, browseFeaturedId);
      expect(items[7].group, 'Podcasts');
    },
  );

  test('100 podcasts with 20 favourites keep 93 podcasts in the node', () {
    final podcasts = [
      for (var i = 0; i < 100; i++)
        Podcast(feedUrl: Uri.parse('https://p.test/$i'), title: 'P$i'),
    ];
    final items = tree(
      stations: favs(20),
      podcasts: podcasts,
    ).children(library)!;
    expect(items.length, browseNodeLimit);
    expect(items.where((i) => i.group == 'Podcasts').length, 93);
    expect(items.where((i) => i.id.startsWith('radio:')).length, 5);
  });

  test('the folder lists every favourite in order, playable', () {
    final items = tree(stations: favs(30)).children(browseAllStationsId)!;
    expect(items.length, 30);
    expect([for (final i in items) i.title].take(3), [
      'Radio 0',
      'Radio 1',
      'Radio 2',
    ]);
    expect(items.last.title, 'Radio 29');
    expect(items.every((i) => i.playable && i.id.startsWith('radio:')), isTrue);
    expect(items.every((i) => i.group == null), isTrue);
  });

  test('the folder is cut at the node limit', () {
    expect(
      tree(stations: favs(130)).children(browseAllStationsId)!.length,
      browseNodeLimit,
    );
  });

  test(
    'the folder item resolves, and a station beyond the inline five too',
    () {
      final t = tree(stations: favs(8));
      expect(t.item(browseAllStationsId)!.title, 'Todas tus emisoras');
      expect(t.station(radioMediaId('id-7')), isNotNull);
      expect(t.item(radioMediaId('id-7'))!.playable, isTrue);
    },
  );

  test('without radio the folder id is unknown', () {
    final t = tree(radio: false, stations: favs(8));
    expect(t.children(browseAllStationsId), isNull);
    expect(t.item(browseAllStationsId), isNull);
  });

  test('Destacadas lists the featured stations as playable items', () {
    final items = tree(featured: [station(7), station(8)])
        .children(browseFeaturedId)!;
    expect([for (final i in items) i.title], ['Radio 7', 'Radio 8']);
    expect(items.every((i) => i.playable), isTrue);
    expect(items.every((i) => i.group == null), isTrue);
  });

  test('a station says "En directo", the playing one its ICY title', () {
    final other = station(1);
    final playing = station(2);
    final items = tree(
      stations: [other, playing],
      playing: playing,
      liveTitle: 'Artist - Song',
    ).children(library)!;
    expect(items[0].subtitle, 'En directo');
    expect(items[1].subtitle, 'Artist - Song');
    final idle = tree(
      stations: [other, playing],
      playing: playing,
    ).children(library)!;
    expect(idle[1].subtitle, 'En directo');
  });

  test('the logo is the art when it is a loadable URL', () {
    final items = tree(
      stations: [
        station(1, favicon: 'https://live.test/1.png'),
        station(2),
        station(3, favicon: 'https://live.test/3.png?token=abc'),
      ],
    ).children(library)!;
    expect(items[0].artUri, Uri.parse('https://live.test/1.png'));
    expect(items[1].artUri, isNull);
    expect(items[2].artUri, isNull);
  });

  test('item and station resolve favourites, featured and the playing one', () {
    final fav = station(1);
    final feat = station(2);
    final now = station(3);
    final t = tree(
      stations: [fav],
      featured: [feat],
      playing: now,
      liveTitle: 'T',
    );
    expect(t.station(radioMediaId('id-1')), fav);
    expect(t.station(radioMediaId('id-2')), feat);
    expect(t.station(radioMediaId('id-3')), now);
    expect(t.station(radioMediaId('nope')), isNull);
    expect(t.station('tab:library'), isNull);
    expect(t.item(radioMediaId('id-3'))!.subtitle, 'T');
    expect(t.item(radioMediaId('nope')), isNull);
    expect(t.item(browseFeaturedId)!.title, 'Destacadas');
  });

  test('without radio the station and featured ids are unknown', () {
    final t = tree(radio: false, stations: [station(1)]);
    expect(t.children(browseFeaturedId), isNull);
    expect(t.station(radioMediaId('id-1')), isNull);
  });

  test('the root still has the four tabs', () {
    final items = tree().children(browseRootId)!;
    expect(items.length, 4);
    expect(items.map((i) => i.id), [
      'tab:up_next',
      'tab:continue',
      'tab:library',
      'tab:lists',
    ]);
  });
}
