import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_parser.dart';
import 'package:blackholecast/domain/plain_text.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _url = Uri.parse('https://orbit.example.com/feed.xml');

String _fixture(String name) =>
    File('test/fixtures/feeds/$name').readAsStringSync();

String _bigFeed(int episodes) {
  final items = [
    for (var i = 0; i < episodes; i++)
      '<item><title>Episode $i</title><guid>g$i</guid>'
          '<description>${'text ' * 40}</description>'
          '<enclosure url="https://cdn.example.com/$i.mp3" length="1" '
          'type="audio/mpeg"/><itunes:duration>12:34</itunes:duration></item>',
  ].join();
  return '<?xml version="1.0"?><rss version="2.0" '
      'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>'
      '<title>Big</title>$items</channel></rss>';
}

/// Fetches [body] with a body-size threshold: `0` parses every body in an
/// isolate, a huge value parses inline.
Future<FeedFetchResult> _fetch(
  List<int> body,
  int isolateMinBytes, {
  String contentType = 'application/rss+xml; charset=utf-8',
}) {
  final client = MockClient(
    (_) async => http.Response.bytes(
      body,
      200,
      headers: {'content-type': contentType, 'etag': '"v1"'},
    ),
  );
  return FeedFetcher(
    client: client,
    userAgent: 'test',
    isolateMinBytes: isolateMinBytes,
  ).fetch(_url);
}

String _episode(Episode e) => [
  e.guid,
  e.title,
  e.description,
  e.link,
  e.imageUrl,
  e.enclosure.url,
  e.enclosure.lengthBytes,
  e.enclosure.mimeType,
  e.publishedAt?.toIso8601String(),
  e.duration,
  e.season,
  e.seasonName,
  e.number,
  e.numberDisplay,
  e.type,
  e.explicit,
  [for (final t in e.transcripts) '${t.url} ${t.mimeType} ${t.language}'],
  e.chapters?.url,
  e.people.map((p) => '${p.name} ${p.role} ${p.group} ${p.href}').toList(),
  [for (final s in e.soundbites) '${s.start} ${s.duration} ${s.title}'],
].join('|');

String _dump(FeedFetchResult result) {
  final r = result as FeedUpdated;
  final p = r.podcast;
  return [
    p.feedUrl,
    p.title,
    p.author,
    p.description,
    p.link,
    p.imageUrl,
    p.language,
    p.type,
    p.fundingUrl,
    p.fundingText,
    p.categories,
    p.people.map((x) => '${x.name} ${x.role}').toList(),
    p.podroll.length,
    r.validators.etag,
    r.validators.lastModified,
    r.movedTo,
    r.bodyHash,
    r.searchNotes?.entries.map((e) => '${e.key}=>${e.value}').toList(),
    [for (final e in p.episodes) _episode(e)],
  ].join('\n');
}

void main() {
  const inline = 1 << 30;

  group('parsing in an isolate gives the inline result', () {
    for (final name in ['full.xml', 'prefixes.xml']) {
      test('fixture $name', () async {
        final body = utf8.encode(_fixture(name));
        expect(_dump(await _fetch(body, 0)), _dump(await _fetch(body, inline)));
      });
    }

    test('a large feed', () async {
      final body = utf8.encode(_bigFeed(2000));
      final off = await _fetch(body, 0);
      expect((off as FeedUpdated).podcast.episodes, hasLength(2000));
      expect(_dump(off), _dump(await _fetch(body, inline)));
    });

    test('a latin1 body with a BOM-less declaration', () async {
      final body = latin1.encode(
        '<?xml version="1.0" encoding="ISO-8859-1"?><rss version="2.0">'
        '<channel><title>Café</title></channel></rss>',
      );
      final off = await _fetch(body, 0, contentType: 'application/xml');
      expect((off as FeedUpdated).podcast.title, 'Café');
      expect(
        _dump(off),
        _dump(await _fetch(body, inline, contentType: 'application/xml')),
      );
    });
  });

  group('search notes (S11): the plain text of each description', () {
    const descriptions = [
      '<p>Hola <b>mundo</b></p><p>Segunda &amp; última</p>',
      'caf&eacute; &#233; &#xE9; &amp;aacute; — ñandú 日本語 🎧',
      '<ul><li>uno</li><li>dos</li></ul><br/>fin',
      '',
      'sin etiquetas',
    ];

    String feed(int copies) =>
        '<?xml version="1.0"?><rss version="2.0">'
        '<channel><title>T</title>${[for (var c = 0; c < copies; c++)
          for (final (i, d) in descriptions.indexed) '<item><title>E$c-$i</title><guid>g$c-$i</guid>'
                '<description><![CDATA[$d]]></description>'
                '<enclosure url="https://cdn.example.com/$c-$i.mp3" '
                'length="1" type="audio/mpeg"/></item>'].join()}</channel></rss>';

    for (final (name, copies) in [('small', 1), ('large', 400)]) {
      test('a $name feed: same in an isolate and in place, and equal to '
          'plainTextFromHtml', () async {
        final body = utf8.encode(feed(copies));
        final off = await _fetch(body, 0) as FeedUpdated;
        final inl = await _fetch(body, inline) as FeedUpdated;
        expect(off.searchNotes, inl.searchNotes);
        final notes = off.searchNotes!;
        for (final e in off.podcast.episodes) {
          final d = e.description ?? '';
          expect(notes[d] ?? '', plainTextFromHtml(d), reason: d);
        }
        expect(notes[descriptions[0]], 'Hola mundo\n\nSegunda & última');
      });
    }

    test('a feed without descriptions has none to prepare', () async {
      final body = utf8.encode(
        '<?xml version="1.0"?><rss version="2.0"><channel><title>T</title>'
        '</channel></rss>',
      );
      expect(((await _fetch(body, 0)) as FeedUpdated).searchNotes, isEmpty);
    });
  });

  group('errors are the same in an isolate', () {
    for (final (name, xml) in [
      ('not an rss feed', '<html><body/></html>'),
      ('not xml', 'plain text'),
      ('no channel', '<rss version="2.0"></rss>'),
    ]) {
      test(name, () async {
        Future<FeedFetchException> failure(int min) async {
          try {
            await _fetch(utf8.encode(xml), min);
          } on FeedFetchException catch (e) {
            return e;
          }
          fail('expected a FeedFetchException');
        }

        final off = await failure(0);
        final inl = await failure(inline);
        expect(off.kind, FeedFetchErrorKind.notAFeed);
        expect(off.kind, inl.kind);
        expect(off.message, inl.message);
        expect(off.statusCode, inl.statusCode);
        expect(off.toString(), inl.toString());
      });
    }
  });

  group('default threshold, default parser', () {
    // A feed of exactly [size] bytes.
    List<int> feedOfSize(int size) {
      const head =
          '<?xml version="1.0"?><rss version="2.0"><channel><title>T</title>';
      const tail = '</channel></rss>';
      final pad = size - head.length - tail.length - '<!---->'.length;
      return utf8.encode('$head<!--${' ' * pad}-->$tail');
    }

    for (final size in [
      FeedFetcher.defaultIsolateMinBytes - 1,
      FeedFetcher.defaultIsolateMinBytes,
      FeedFetcher.defaultIsolateMinBytes + 1,
    ]) {
      test('a body of $size bytes parses with the same result', () async {
        final body = feedOfSize(size);
        expect(body, hasLength(size));
        final result = await FeedFetcher(
          client: MockClient(
            (_) async =>
                http.Response.bytes(body, 200, headers: {'etag': '"v1"'}),
          ),
          userAgent: 'test',
        ).fetch(_url);
        expect((result as FeedUpdated).podcast.title, 'T');
        expect(_dump(result), _dump(await _fetch(body, inline)));
      });
    }
  });

  group('an injected parser always runs in place', () {
    final big = utf8.encode(_bigFeed(200));
    Future<FeedFetchResult> fetchWith(FeedParser parser) => FeedFetcher(
      client: MockClient((_) async => http.Response.bytes(big, 200)),
      userAgent: 'test',
      parser: parser,
    ).fetch(_url);

    test('even one that cannot be sent to an isolate', () async {
      expect(big.length, greaterThan(FeedFetcher.defaultIsolateMinBytes));
      final seen = <String>[];
      final result = await fetchWith(_Recording(seen));
      expect(seen, ['parsed']);
      expect((result as FeedUpdated).podcast.title, 'recorded');
    });

    test('and its exception type reaches the caller unchanged', () async {
      await expectLater(
        fetchWith(_Failing(StateError('parser bug'))),
        throwsA(isA<StateError>()),
      );
    });

    test('a FeedFormatException from it is notAFeed', () async {
      await expectLater(
        fetchWith(_Failing(const FeedFormatException('x'))),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.notAFeed,
          ),
        ),
      );
    });
  });
}

/// A parser holding a closure: it cannot be sent to an isolate.
class _Recording extends FeedParser {
  _Recording(this.log);

  final List<String> log;

  @override
  Podcast parse(String xml, {required Uri feedUrl}) {
    log.add('parsed');
    return Podcast(feedUrl: feedUrl, title: 'recorded');
  }
}

class _Failing extends FeedParser {
  _Failing(this.error);

  final Object error;

  @override
  Podcast parse(String xml, {required Uri feedUrl}) => throw error;
}
