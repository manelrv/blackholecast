import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_discovery_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Podroll, people and soundbites are stored with the feed and replaced by
/// every refresh (discovery T3); the person lookup joins them.
String _feed(
  String title, {
  String channel = '',
  Map<String, String> items = const {},
}) =>
    '<?xml version="1.0"?><rss version="2.0" '
    'xmlns:podcast="https://podcastindex.org/namespace/1.0" '
    'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>'
    '<title>$title</title>$channel'
    '${items.entries.map((e) => '<item><title>${e.key}</title>'
        '<guid>${e.key}</guid><enclosure url="https://cdn.example.com/${e.key}.mp3" '
        'type="audio/mpeg"/>${e.value}</item>').join()}'
    '</channel></rss>';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Map<String, String> bodies;
  late AppDatabase db;
  late DriftPodcastRepository podcasts;
  late DriftDiscoveryRepository discovery;
  final a = Uri.parse('https://a.example.com/feed');
  final b = Uri.parse('https://b.example.com/feed');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    bodies = {};
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (r) async => http.Response(
            bodies[r.url.toString()] ?? '',
            bodies.containsKey(r.url.toString()) ? 200 : 404,
            headers: {'content-type': 'application/rss+xml; charset=utf-8'},
          ),
        ),
        userAgent: 'test',
      ),
    );
    discovery = DriftDiscoveryRepository(db);
  });
  tearDown(() => db.close());

  test('subscribe stores the podroll, the people and the soundbites', () async {
    bodies['$a'] = _feed(
      'Alpha',
      channel:
          '<podcast:podroll><podcast:remoteItem feedGuid="g" '
          'feedUrl="https://c.example.com/rss" title="C" medium="podcast"/>'
          '<podcast:remoteItem feedGuid="only-guid"/></podcast:podroll>'
          '<podcast:person role="host" href="https://ada.example.com/">'
          'Ada</podcast:person>',
      items: {
        'e1':
            '<podcast:person role="guest">Joan</podcast:person>'
            '<podcast:soundbite startTime="12.5" duration="30">Clip'
            '</podcast:soundbite>',
      },
    );
    await podcasts.subscribe(a);

    final podroll = await discovery.watchPodroll(a).first;
    expect(podroll.map((i) => i.feedGuid), ['g', 'only-guid']);
    expect(podroll[0].feedUrl, Uri.parse('https://c.example.com/rss'));
    expect(podroll[0].title, 'C');
    expect(podroll[0].medium, 'podcast');
    expect(podroll[1].feedUrl, isNull);

    final people = await discovery.watchPodcastPeople(a).first;
    expect(people.single.name, 'Ada');
    expect(people.single.href, Uri.parse('https://ada.example.com'));
    expect(
      (await discovery.watchEpisodePeople(a, 'e1').first).single.role,
      'guest',
    );
    final bites = await discovery.watchSoundbites(a, 'e1').first;
    expect(bites.single.start, const Duration(seconds: 12, milliseconds: 500));
    expect(bites.single.duration, const Duration(seconds: 30));
    expect(bites.single.title, 'Clip');
    // Another episode and another feed have none.
    expect(await discovery.watchSoundbites(a, 'other').first, isEmpty);
    expect(await discovery.watchPodroll(b).first, isEmpty);
  });

  test('the categories of the followed feeds are stored with the feed and '
      'replaced by a refresh; an unfollowed feed has none', () async {
    bodies['$a'] = _feed(
      'Alpha',
      channel:
          '<itunes:category text="History"/>'
          '<itunes:category text="Arts"><itunes:category text="Books"/>'
          '</itunes:category>',
    );
    bodies['$b'] = _feed('Beta', channel: '<itunes:category text="Science"/>');
    await podcasts.subscribe(a);
    await podcasts.subscribe(b);
    expect(await discovery.watchFeedCategories().first, {
      a: ['History', 'Arts', 'Books'],
      b: ['Science'],
    });

    bodies['$a'] = _feed('Alpha', channel: '<itunes:category text="Music"/>');
    await podcasts.refresh(a);
    await podcasts.unsubscribe(b);
    expect(await discovery.watchFeedCategories().first, {
      a: ['Music'],
    });
  });

  test('recent soundbites: the first clip of the newest episodes of followed '
      'feeds', () async {
    bodies['$a'] = _feed(
      'Alpha',
      items: {
        'old':
            '<pubDate>Mon, 01 Jan 2024 10:00:00 GMT</pubDate>'
            '<podcast:soundbite startTime="1" duration="5">Old</podcast:soundbite>',
        'new':
            '<pubDate>Mon, 01 Jun 2026 10:00:00 GMT</pubDate>'
            '<podcast:soundbite startTime="10" duration="20">First'
            '</podcast:soundbite>'
            '<podcast:soundbite startTime="40" duration="20">Second'
            '</podcast:soundbite>',
        'none': '<pubDate>Mon, 01 Jul 2026 10:00:00 GMT</pubDate>',
      },
    );
    bodies['$b'] = _feed(
      'Beta',
      items: {
        'b1':
            '<pubDate>Mon, 01 Mar 2026 10:00:00 GMT</pubDate>'
            '<podcast:soundbite startTime="2" duration="9"/>',
      },
    );
    await podcasts.subscribe(a);
    await podcasts.subscribe(b);

    final all = await discovery.watchRecentSoundbites().first;
    expect(all.map((e) => e.guid), ['new', 'b1', 'old']);
    expect(all.first.feedUrl, a);
    expect(all.first.soundbite.title, 'First');
    expect(all.first.soundbite.start, const Duration(seconds: 10));
    expect(all[1].soundbite.title, isNull);
    expect(
      (await discovery.watchRecentSoundbites(limit: 2).first).map(
        (e) => e.guid,
      ),
      ['new', 'b1'],
    );

    await podcasts.unsubscribe(b);
    expect((await discovery.watchRecentSoundbites().first).map((e) => e.guid), [
      'new',
      'old',
    ]);
  });

  test('a refresh replaces what the feed says; a feed without the tags '
      'leaves none', () async {
    bodies['$a'] = _feed(
      'Alpha',
      channel: '<podcast:person>Ada</podcast:person>',
      items: {'e1': '<podcast:soundbite startTime="1" duration="5"/>'},
    );
    await podcasts.subscribe(a);
    bodies['$a'] = _feed(
      'Alpha 2',
      channel: '<podcast:person>Grace</podcast:person>',
      items: {'e1': '<podcast:person>Joan</podcast:person>'},
    );
    await podcasts.refresh(a);
    expect((await discovery.watchPodcastPeople(a).first).map((p) => p.name), [
      'Grace',
    ]);
    expect(await discovery.watchSoundbites(a, 'e1').first, isEmpty);
    expect(
      (await discovery.watchEpisodePeople(a, 'e1').first).single.name,
      'Joan',
    );

    bodies['$a'] = _feed('Alpha 3', items: {'e1': ''});
    await podcasts.refresh(a);
    expect(await discovery.watchPodcastPeople(a).first, isEmpty);
    expect(await discovery.watchEpisodePeople(a, 'e1').first, isEmpty);
  });

  test('the watch streams emit again after a refresh', () async {
    bodies['$a'] = _feed('Alpha', items: {'e1': ''});
    await podcasts.subscribe(a);
    final emitted = <List<String>>[];
    final sub = discovery
        .watchPodcastPeople(a)
        .listen((p) => emitted.add([for (final x in p) x.name]));
    await pumpEventQueue();
    bodies['$a'] = _feed(
      'Alpha',
      channel: '<podcast:person>Ada</podcast:person>',
      items: {'e1': ''},
    );
    await podcasts.refresh(a);
    await pumpEventQueue();
    await sub.cancel();
    expect(emitted.first, isEmpty);
    expect(emitted.last, ['Ada']);
  });

  group('person lookup', () {
    Future<void> subscribeBoth() async {
      bodies['$a'] = _feed(
        'Alpha',
        channel:
            '<podcast:person href="https://ada.example.com/">Ada Lovelace'
            '</podcast:person>',
        items: {
          'e1':
              '<podcast:person role="guest" href="https://ADA.example.com">'
              'A. Lovelace</podcast:person>'
              '<podcast:person role="guest">Joan Ferrer</podcast:person>',
        },
      );
      bodies['$b'] = _feed(
        'Beta',
        items: {
          'e2':
              '<podcast:person role="co-host" href="https://ada.example.com/#me">'
              'Ada L.</podcast:person>',
          'e3':
              '<podcast:person role="guest">  joan   FERRER </podcast:person>',
        },
      );
      await podcasts.subscribe(a);
      await podcasts.subscribe(b);
    }

    test('by link when the person has one, whatever the name', () async {
      await subscribeBoth();
      final match = await discovery
          .watchPerson(
            Person(
              name: 'Ada Lovelace',
              href: Uri.parse('https://ada.example.com/'),
            ),
          )
          .first;
      expect(match.byLink, isTrue);
      expect(
        [for (final x in match.appearances) (x.feedUrl, x.guid, x.role)],
        unorderedEquals([
          (a, null, 'host'),
          (a, 'e1', 'guest'),
          (b, 'e2', 'co-host'),
        ]),
      );
    });

    test('by normalized name when the person has no link', () async {
      await subscribeBoth();
      final match = await discovery
          .watchPerson(const Person(name: 'Joan Ferrer', role: 'guest'))
          .first;
      expect(match.byLink, isFalse);
      expect([
        for (final x in match.appearances) (x.feedUrl, x.guid),
      ], unorderedEquals([(a, 'e1'), (b, 'e3')]));
    });

    test('an unfollowed podcast is not listed, and returns when followed '
        'again', () async {
      await subscribeBoth();
      await podcasts.unsubscribe(b);
      final byName = const Person(name: 'Joan Ferrer');
      expect(
        (await discovery.watchPerson(byName).first).appearances.map(
          (x) => x.feedUrl,
        ),
        [a],
      );
      await podcasts.subscribe(b);
      expect(
        (await discovery.watchPerson(byName).first).appearances,
        hasLength(2),
      );
    });

    test('nobody found is an empty match', () async {
      await subscribeBoth();
      final match = await discovery
          .watchPerson(const Person(name: 'Nobody'))
          .first;
      expect(match.appearances, isEmpty);
    });
  });
}
