import 'dart:io';

import 'package:blackholecast/data/feed/feed_parser.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

final _feedUrl = Uri.parse('https://orbit.example.com/feed.xml');

String _fixture(String name) =>
    File('test/fixtures/feeds/$name').readAsStringSync();

String _rss(String channelBody) =>
    '<rss version="2.0"><channel>$channelBody</channel></rss>';

const _parser = FeedParser();

void main() {
  _htmlReferenceTests();
  _fundingTests();
  group('full feed', () {
    late Podcast podcast;

    setUp(
      () => podcast = _parser.parse(_fixture('full.xml'), feedUrl: _feedUrl),
    );

    test('reads channel fields', () {
      expect(podcast.feedUrl, _feedUrl);
      expect(podcast.title, 'Orbit Notes');
      expect(podcast.author, 'Ada Example');
      expect(podcast.description, 'Short talks about small telescopes.');
      expect(podcast.link, Uri.parse('https://orbit.example.com/'));
      expect(
        podcast.imageUrl,
        Uri.parse('https://orbit.example.com/cover.jpg'),
      );
      expect(podcast.language, 'en-us');
      expect(podcast.type, PodcastType.serial);
    });

    test('keeps playable, unique, safe items in feed order', () {
      expect(podcast.episodes.map((e) => e.guid), [
        'orbit-s2e3',
        'https://orbit.example.com/trailer',
        'https://cdn.example.com/orbit/no-guid.mp3',
      ]);
    });

    test('reads every field of a Podcasting 2.0 episode', () {
      final e = podcast.episodes[0];
      expect(e.title, 'Choosing a mount');
      expect(e.description, '<p>Rich <b>show notes</b>.</p>');
      expect(e.link, Uri.parse('https://orbit.example.com/s2e3'));
      expect(e.imageUrl, Uri.parse('https://orbit.example.com/s2e3.jpg'));
      expect(e.publishedAt, DateTime.utc(2026, 11, 10, 7));
      expect(e.duration, const Duration(hours: 1, minutes: 2, seconds: 3));
      expect(
        e.enclosure.url,
        Uri.parse('https://cdn.example.com/orbit/s2e3.mp3'),
      );
      expect(e.enclosure.lengthBytes, 12345678);
      expect(e.enclosure.mimeType, 'audio/mpeg');
      expect(e.explicit, isFalse);
      expect(e.type, EpisodeType.full);
    });

    test('podcast:season and podcast:episode win over itunes tags', () {
      final e = podcast.episodes[0];
      expect(e.season, 2);
      expect(e.seasonName, 'Mounts and Tripods');
      expect(e.number, 3.5);
      expect(e.numberDisplay, 'Ep. 3½');
    });

    test('reads transcripts with url and type, skipping incomplete ones', () {
      final transcripts = podcast.episodes[0].transcripts;
      expect(transcripts, hasLength(2));
      expect(
        transcripts[0].url,
        Uri.parse('https://orbit.example.com/s2e3.vtt'),
      );
      expect(transcripts[0].mimeType, 'text/vtt');
      expect(transcripts[0].rel, 'captions');
      expect(transcripts[0].language, isNull);
      expect(
        transcripts[1].url,
        Uri.parse('https://orbit.example.com/s2e3-es.srt'),
      );
      expect(transcripts[1].mimeType, 'application/x-subrip');
      expect(transcripts[1].language, 'es');
    });

    test('reads the chapters reference', () {
      final chapters = podcast.episodes[0].chapters!;
      expect(
        chapters.url,
        Uri.parse('https://orbit.example.com/s2e3-chapters.json'),
      );
      expect(chapters.mimeType, 'application/json+chapters');
    });

    test('falls back to itunes tags and resolves relative URLs', () {
      final e = podcast.episodes[1];
      expect(e.season, 1);
      expect(e.seasonName, isNull);
      expect(e.number, 1);
      expect(e.numberDisplay, isNull);
      expect(e.type, EpisodeType.trailer);
      expect(e.explicit, isTrue);
      expect(e.description, 'Summary from itunes.');
      expect(
        e.enclosure.url,
        Uri.parse('https://orbit.example.com/media/trailer.mp3'),
      );
      expect(e.enclosure.lengthBytes, isNull);
      expect(e.transcripts, isEmpty);
      expect(e.chapters, isNull);
    });

    test('tolerates missing guid, bad length and bad date', () {
      final e = podcast.episodes[2];
      expect(e.title, 'No guid here');
      expect(e.type, EpisodeType.bonus);
      expect(e.enclosure.lengthBytes, isNull);
      expect(e.publishedAt, isNull);
      expect(e.duration, isNull);
      expect(e.season, isNull);
      expect(e.number, isNull);
      expect(e.explicit, isNull);
    });
  });

  test('matches namespaces by URI, whatever the prefix', () {
    final podcast = _parser.parse(_fixture('prefixes.xml'), feedUrl: _feedUrl);

    expect(podcast.author, 'Bo Example');
    expect(podcast.imageUrl, Uri.parse('https://soup.example.com/logo.png'));
    expect(podcast.type, PodcastType.episodic);
    final e = podcast.episodes.single;
    expect(e.duration, const Duration(seconds: 95));
    expect(e.season, 4);
    expect(e.number, 7);
    expect(e.chapters!.url, Uri.parse('https://soup.example.com/1.json'));
  });

  test('accepts the usual prefixes when the feed forgets to declare them', () {
    final podcast = _parser.parse(
      _rss('''
        <title>Undeclared</title>
        <itunes:author>Cy Example</itunes:author>
        <item>
          <guid>u1</guid>
          <enclosure url="https://u.example.com/1.mp3"/>
          <podcast:season>3</podcast:season>
          <itunes:duration>60</itunes:duration>
        </item>'''),
      feedUrl: _feedUrl,
    );

    expect(podcast.author, 'Cy Example');
    expect(podcast.episodes.single.season, 3);
    expect(podcast.episodes.single.duration, const Duration(minutes: 1));
    expect(podcast.episodes.single.title, '');
  });

  test('falls back to the feed host when the channel has no title', () {
    final podcast = _parser.parse(_rss('<item/>'), feedUrl: _feedUrl);

    expect(podcast.title, 'orbit.example.com');
    expect(podcast.episodes, isEmpty);
  });

  test('ignores a byte order mark before the XML declaration', () {
    final podcast = _parser.parse(
      '\uFEFF<?xml version="1.0"?>${_rss('<title>BOM</title>')}',
      feedUrl: _feedUrl,
    );

    expect(podcast.title, 'BOM');
  });

  test('never expands DTD entities', () {
    final podcast = _parser.parse(
      '<?xml version="1.0"?>'
      '<!DOCTYPE rss [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>'
      '${_rss('<title>&xxe;</title>')}',
      feedUrl: _feedUrl,
    );

    expect(podcast.title, '&xxe;');
  });

  group('rejects input that is not an RSS feed', () {
    final cases = {
      'empty': '',
      'not XML': 'Hello, world',
      'malformed XML': '<rss><channel></rss>',
      'HTML page': '<html><body>Not a feed</body></html>',
      'Atom feed':
          '<feed xmlns="http://www.w3.org/2005/Atom"><title>A</title></feed>',
      'RSS without channel': '<rss version="2.0"></rss>',
    };

    cases.forEach((name, input) {
      test(name, () {
        expect(
          () => _parser.parse(input, feedUrl: _feedUrl),
          throwsA(isA<FeedFormatException>()),
        );
      });
    });
  });
}

/// `podcast:funding` of the channel (D23, S3).
void _fundingTests() {
  Podcast read(String body) =>
      _parser.parse(_rss('<title>T</title>$body'), feedUrl: _feedUrl);

  group('podcast:funding', () {
    test('reads the url and the trimmed text', () {
      final p = read(
        '<podcast:funding url="https://example.com/donate">'
        '  Support the show \n</podcast:funding>',
      );
      expect(p.fundingUrl, 'https://example.com/donate');
      expect(p.fundingText, 'Support the show');
    });

    test('the text is optional', () {
      final p = read('<podcast:funding url="http://example.com/d"/>');
      expect(p.fundingUrl, 'http://example.com/d');
      expect(p.fundingText, isNull);
      expect(
        read('<podcast:funding url="http://example.com/d">  </podcast:funding>')
            .fundingText,
        isNull,
      );
    });

    test('the first funding with a valid http(s) url wins', () {
      final p = read(
        '''
        <podcast:funding>No url</podcast:funding>
        <podcast:funding url="ftp://example.com/x">FTP</podcast:funding>
        <podcast:funding url="javascript:alert(1)">JS</podcast:funding>
        <podcast:funding url="/relative">Relative</podcast:funding>
        <podcast:funding url="https://first.example.com/">First</podcast:funding>
        <podcast:funding url="https://second.example.com/">Second</podcast:funding>''',
      );
      expect(p.fundingUrl, 'https://first.example.com/');
      expect(p.fundingText, 'First');
    });

    test('text is cut at 128 characters', () {
      final p = read(
        '<podcast:funding url="https://example.com/">${'a' * 200}'
        '</podcast:funding>',
      );
      expect(p.fundingText, 'a' * 128);
      final exact = read(
        '<podcast:funding url="https://example.com/">${'b' * 128}'
        '</podcast:funding>',
      );
      expect(exact.fundingText, 'b' * 128);
    });

    test('none, an item level one, or no valid url gives null', () {
      var p = read('');
      expect([p.fundingUrl, p.fundingText], [null, null]);
      p = _parser.parse(
        _rss('''
          <title>T</title>
          <item><guid>g</guid><enclosure url="https://u.example.com/1.mp3"/>
            <podcast:funding url="https://example.com/">Item</podcast:funding>
          </item>'''),
        feedUrl: _feedUrl,
      );
      expect(p.fundingUrl, isNull);
      p = read('<podcast:funding url="mailto:a@b.c">Mail</podcast:funding>');
      expect([p.fundingUrl, p.fundingText], [null, null]);
    });

    test('the url is kept as written: no parameters are added', () {
      final p = read(
        '<podcast:funding url="https://example.com/d?x=1#top">Go</podcast:funding>',
      );
      expect(p.fundingUrl, 'https://example.com/d?x=1#top');
    });
  });

  group('funding contract', () {
    test('S3 chooses first valid channel URL and truncates after trim', () {
      final feed = const FeedParser().parse(
        '''<rss xmlns:p="https://podcastindex.org/namespace/1.0"><channel>
    <item><p:funding url="https://item.test/">wrong level</p:funding></item>
    <p:funding url="//relative.test/"/><p:funding url="https:///no-host"/>
    <p:funding url="http://creator.test/support?ref=feed&amp;sig=a#here">  ${'🎧' * 129}  </p:funding>
    <p:funding url="https://later.test/"/>
    </channel></rss>''',
        feedUrl: Uri.parse('https://example.test/feed'),
      );
      expect(
        feed.fundingUrl,
        'http://creator.test/support?ref=feed&sig=a#here',
      );
      expect(feed.fundingText, '🎧' * 128);
    });
    test(
      'S3 preserves the feed URL spelling for already-escaped signed URLs',
      () {
        const raw = 'https://creator.test/donate?next=%2fmember&sig=AbC123';
        final feed = const FeedParser().parse(
          '<rss xmlns:p="https://podcastindex.org/namespace/1.0"><channel>'
          '<p:funding url="${raw.replaceAll('&', '&amp;')}"/>'
          '</channel></rss>',
          feedUrl: Uri.parse('https://example.test/feed'),
        );
        expect(feed.fundingUrl, raw);
      },
    );
  });
}

String _item(String body) =>
    '<item><enclosure url="https://orbit.example.com/a.mp3" '
    'type="audio/mpeg"/>$body</item>';

void _htmlReferenceTests() {
  group('character references left in plain-text fields', () {
    test('decodes author and channel title, once', () {
      final podcast = _parser.parse(
        _rss(
          '<title><![CDATA[Horizonte &#8211; Iker]]></title>'
          '<itunes:author>Horizonte &amp;#8211; Iker Jim&#233;nez'
          '</itunes:author>',
        ).replaceFirst(
          '<rss ',
          '<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" ',
        ),
        feedUrl: _feedUrl,
      );
      expect(podcast.title, 'Horizonte – Iker');
      expect(podcast.author, 'Horizonte – Iker Jiménez');
    });

    test('decodes item titles, decimal and hex', () {
      final podcast = _parser.parse(
        _rss(
          '<title>T</title>'
          '${_item('<title>It&amp;#8217;s &amp;#x2013; ok</title>')}',
        ),
        feedUrl: _feedUrl,
      );
      expect(podcast.episodes.single.title, 'It’s – ok');
    });

    test('keeps AT&T and invalid references as written', () {
      final podcast = _parser.parse(
        _rss(
          '<title>AT&amp;T</title>'
          '${_item('<title>x &amp;#99999999; y &#99999999;</title>')}',
        ),
        feedUrl: _feedUrl,
      );
      expect(podcast.title, 'AT&T');
      expect(podcast.episodes.single.title, 'x &#99999999; y &#99999999;');
    });

    test('decodes labels but leaves description and notes as HTML', () {
      final podcast = _parser.parse(
        _rss(
          '<title>T</title><description><![CDATA[<p>a &#8211; b &amp; c</p>]]>'
          '</description>'
          '${_item('<title>E</title><description>&lt;p&gt;x &amp;#8211; y&lt;/p&gt;</description>'
          '<podcast:season name="S &amp;#8211; 1">1</podcast:season>')}',
        ).replaceFirst(
          '<rss ',
          '<rss xmlns:podcast="https://podcastindex.org/namespace/1.0" ',
        ),
        feedUrl: _feedUrl,
      );
      expect(podcast.description, '<p>a &#8211; b &amp; c</p>');
      expect(podcast.episodes.single.description, '<p>x &#8211; y</p>');
      expect(podcast.episodes.single.seasonName, 'S – 1');
    });
  });
}
