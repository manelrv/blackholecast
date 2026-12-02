import 'package:blackholecast/data/feed/feed_parser.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

/// Podcasting 2.0 discovery tags (discovery T3): `podcast:podroll`,
/// `podcast:person` and `podcast:soundbite`.
final _feedUrl = Uri.parse('https://orbit.example.com/feed.xml');

const _parser = FeedParser();

Podcast _parse(String channel, {String items = ''}) => _parser.parse(
  '<rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">'
  '<channel><title>T</title>$channel$items</channel></rss>',
  feedUrl: _feedUrl,
);

String _item(String body, {String guid = 'g1', String extra = ''}) =>
    '<item><guid>$guid</guid><title>E</title>'
    '<enclosure url="https://cdn.example.com/$guid.mp3" type="audio/mpeg"/>'
    '$extra$body</item>';

void main() {
  group('itunes:category', () {
    Podcast withCategories(String body) => _parser.parse(
      '<rss version="2.0" '
      'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">'
      '<channel><title>T</title>$body</channel></rss>',
      feedUrl: _feedUrl,
    );

    test(
      'reads the names, nested ones after their parent, without repeats',
      () {
        final p = withCategories('''
<itunes:category text="Arts"><itunes:category text="Books"/></itunes:category>
<itunes:category text="History"/>
<itunes:category text=" history "/>
<itunes:category text=""/>''');
        expect(p.categories, ['Arts', 'Books', 'History']);
      },
    );

    test('keeps at most ten', () {
      final p = withCategories(
        [for (var i = 0; i < 15; i++) '<itunes:category text="C$i"/>'].join(),
      );
      expect(p.categories, hasLength(10));
    });

    test('a feed without any has none', () {
      expect(withCategories('').categories, isEmpty);
    });
  });

  group('podcast:podroll', () {
    test('reads the remote items of the channel in feed order', () {
      final p = _parse('''
<podcast:podroll>
  <podcast:remoteItem feedGuid="guid-a" feedUrl="https://a.example.com/rss" title="Alpha" medium="podcast"/>
  <podcast:remoteItem feedGuid="guid-b" title="Only a guid"/>
  <podcast:remoteItem feedUrl="https://c.example.com/rss"/>
</podcast:podroll>''');
      expect(p.podroll, hasLength(3));
      expect(p.podroll[0].feedGuid, 'guid-a');
      expect(p.podroll[0].feedUrl, Uri.parse('https://a.example.com/rss'));
      expect(p.podroll[0].title, 'Alpha');
      expect(p.podroll[0].medium, 'podcast');
      expect(p.podroll[1].feedGuid, 'guid-b');
      expect(p.podroll[1].feedUrl, isNull);
      expect(p.podroll[2].feedGuid, isNull);
      expect(p.podroll[2].feedUrl, Uri.parse('https://c.example.com/rss'));
    });

    test('drops items with neither a guid nor an http(s) feed url, and '
        'repeated feeds', () {
      final p = _parse('''
<podcast:podroll>
  <podcast:remoteItem title="Nothing"/>
  <podcast:remoteItem feedUrl="ftp://a.example.com/rss"/>
  <podcast:remoteItem feedUrl="javascript:alert(1)" feedGuid="  "/>
  <podcast:remoteItem feedGuid="guid-a" feedUrl="https://a.example.com/rss"/>
  <podcast:remoteItem feedGuid="guid-a" feedUrl="https://a.example.com/rss" title="Again"/>
</podcast:podroll>''');
      expect(p.podroll, hasLength(1));
      expect(p.podroll.single.title, isNull);
    });

    test('a feed without a podroll has none', () {
      expect(_parse('').podroll, isEmpty);
    });
  });

  group('podcast:person', () {
    test('reads name, role, group, image and link, with defaults', () {
      final p = _parse('''
<podcast:person role="Guest" group="Cast" img="https://i.example.com/a.jpg" href="https://a.example.com/">Ada  Lovelace</podcast:person>
<podcast:person>Grace Hopper</podcast:person>''');
      expect(p.people, hasLength(2));
      final ada = p.people[0];
      expect(ada.name, 'Ada  Lovelace');
      expect(ada.role, 'guest');
      expect(ada.group, 'cast');
      expect(ada.imageUrl, Uri.parse('https://i.example.com/a.jpg'));
      expect(ada.href, Uri.parse('https://a.example.com/'));
      final grace = p.people[1];
      expect(grace.name, 'Grace Hopper');
      expect(grace.role, 'host');
      expect(grace.group, 'cast');
      expect(grace.imageUrl, isNull);
      expect(grace.href, isNull);
    });

    test('reads the people of an item apart from those of the channel', () {
      final p = _parse(
        '<podcast:person>Host</podcast:person>',
        items: _item('<podcast:person role="guest">Visitor</podcast:person>'),
      );
      expect(p.people.map((x) => x.name), ['Host']);
      expect(p.episodes.single.people.map((x) => x.name), ['Visitor']);
      expect(p.episodes.single.people.single.role, 'guest');
    });

    test('ignores a person without a name and unsafe links', () {
      final p = _parse(
        '''
<podcast:person role="host">   </podcast:person>
<podcast:person img="data:image/png;base64,AAAA" href="javascript:alert(1)">Eve</podcast:person>''',
      );
      expect(p.people.map((x) => x.name), ['Eve']);
      expect(p.people.single.imageUrl, isNull);
      expect(p.people.single.href, isNull);
    });
  });

  group('podcast:soundbite', () {
    test('reads start, duration and title', () {
      final p = _parse(
        '',
        items: _item(
          '<podcast:soundbite startTime="73.5" duration="60">The best bit'
          '</podcast:soundbite>'
          '<podcast:soundbite startTime="10" duration="30"/>',
        ),
      );
      final bites = p.episodes.single.soundbites;
      expect(bites, hasLength(2));
      expect(bites[0].start, const Duration(seconds: 73, milliseconds: 500));
      expect(bites[0].duration, const Duration(seconds: 60));
      expect(bites[0].title, 'The best bit');
      expect(bites[1].title, isNull);
    });

    test('ignores negative, missing, non numeric and too long values', () {
      final p = _parse(
        '',
        items: _item('''
<podcast:soundbite startTime="-5" duration="30"/>
<podcast:soundbite startTime="5" duration="0"/>
<podcast:soundbite startTime="5" duration="-1"/>
<podcast:soundbite startTime="5" duration="121"/>
<podcast:soundbite startTime="abc" duration="30"/>
<podcast:soundbite duration="30"/>
<podcast:soundbite startTime="5"/>
<podcast:soundbite startTime="NaN" duration="30"/>
<podcast:soundbite startTime="5" duration="120">Edge</podcast:soundbite>'''),
      );
      expect(p.episodes.single.soundbites.map((s) => s.title), ['Edge']);
    });

    test('ignores a soundbite that starts after the episode ends', () {
      final p = _parse(
        '',
        items: _item(
          '<podcast:soundbite startTime="700" duration="30"/>'
          '<podcast:soundbite startTime="100" duration="30"/>',
          extra:
              '<itunes:duration xmlns:itunes="http://www.itunes.com/dtds/'
              'podcast-1.0.dtd">600</itunes:duration>',
        ),
      );
      expect(p.episodes.single.soundbites.map((s) => s.start.inSeconds), [100]);
    });
  });

  test('the trailer type of an item is still read', () {
    final p = _parse(
      '',
      items: _item(
        '',
        extra:
            '<itunes:episodeType xmlns:itunes="http://www.itunes.com/dtds/'
            'podcast-1.0.dtd">trailer</itunes:episodeType>',
      ),
    );
    expect(p.episodes.single.type, EpisodeType.trailer);
  });
}
