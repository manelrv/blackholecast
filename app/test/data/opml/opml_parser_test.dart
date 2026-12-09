import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> fixture(String name) =>
    File('test/fixtures/opml/$name').readAsBytesSync();

List<OpmlPair> pairs(String name) => [
  for (final f in parseOpml(fixture(name))) (f.title, f.feedUrl.toString()),
];

typedef OpmlPair = (String, String);

void main() {
  group('parseOpml', () {
    test('reads a flat list with title, feed url and website', () {
      final feeds = parseOpml(fixture('flat.opml'));
      expect(pairs('flat.opml'), [
        ('Orbit Notes', 'https://orbit.example.com/feed.xml'),
        ('Night Garden Radio', 'http://garden.example.org/rss'),
        ('Slow Tide', 'https://slowtide.example.net/podcast.rss'),
      ]);
      expect(feeds[0].htmlUrl, Uri.parse('https://orbit.example.com/'));
      expect(feeds[2].htmlUrl, isNull);
    });

    test('walks nested categories of any depth and skips folders', () {
      expect(pairs('nested.opml'), [
        ('Orbit Notes', 'https://orbit.example.com/feed.xml'),
        ('Pulsar Hour', 'https://pulsar.example.com/feed'),
        ('Night Garden', 'https://garden.example.org/rss'),
        ('Top level show', 'https://top.example.com/rss'),
      ]);
    });

    test('takes the title from title, then text, then the host', () {
      expect(pairs('text_only.opml'), [
        ('Only Text Title', 'https://texty.example.com/feed'),
        ('untitled.example.com', 'https://untitled.example.com/feed'),
        ('Text wins when title is blank', 'https://blank.example.com/feed'),
        ('Title wins', 'https://both.example.com/feed'),
      ]);
    });

    test('falls back to url, accepts any type and trims the address', () {
      expect(pairs('url_attr.opml'), [
        ('Linked Show', 'https://linked.example.com/feed.xml'),
        ('No type at all', 'https://notype.example.com/feed.xml'),
        ('xmlUrl beats url', 'https://primary.example.com/feed'),
        ('Whitespace url', 'https://spaced.example.com/feed'),
      ]);
    });

    test('de-duplicates by normalized feed url, first wins', () {
      expect(pairs('duplicates.opml'), [
        ('First copy', 'https://dup.example.com/feed#frag'),
        ('Different query', 'https://dup.example.com/feed?token=abc'),
      ]);
    });

    test('keeps only http and https feeds', () {
      expect(pairs('non_http.opml'), [
        ('Fine', 'https://fine.example.com/feed.xml'),
      ]);
    });

    test('keeps tokenized and private urls as written', () {
      expect(pairs('private_tokens.opml'), [
        (
          'Members only',
          'https://members.example.com/feed/9f8e7d6c5b4a?auth=Zm9vYmFy&uid=42',
        ),
        ('With userinfo', 'https://reader:s3cret@private.example.com/feed.xml'),
      ]);
    });

    test('skips a UTF-8 byte order mark', () {
      expect(pairs('bom.opml'), [
        ('Ñandú Radio', 'https://nandu.example.com/feed'),
      ]);
    });

    test('honours an ISO-8859-1 declaration', () {
      expect(pairs('latin1.opml'), [
        ('Café über Señor', 'https://latin.example.com/feed'),
      ]);
    });

    test('tolerates blank lines before the declaration and loose layout', () {
      expect(pairs('whitespace.opml'), [
        ('Loose layout', 'https://loose.example.com/feed'),
      ]);
    });

    test('decodes entities, tolerates HTML ones and bare ampersands', () {
      expect(pairs('entities.opml'), [
        ('Tom & Jerry\'s "Hour"', 'https://tj.example.com/feed?a=1&b=2'),
        ('Café Society', 'https://cafe.example.com/feed'),
        ('Double & escaped', 'https://double.example.com/feed'),
        ('Bare & loose & ampersand', 'https://bare.example.com/feed?x=1&y=2'),
        ('Custom entity', 'https://custom.example.com/feed'),
        ('Emoji \u{1F3A7} show', 'https://emoji.example.com/feed'),
      ]);
    });

    test('never expands entities declared in a DTD', () {
      final titles = parseOpml(fixture('entities.opml')).map((f) => f.title);
      expect(titles.any((t) => t.contains('should never')), isFalse);
    });

    test('an OPML without feeds gives an empty list', () {
      expect(parseOpml(fixture('empty_body.opml')), isEmpty);
    });

    test('rejects text that is not XML', () {
      expect(
        () => parseOpml(fixture('junk.txt')),
        throwsA(
          isA<OpmlParseException>().having(
            (e) => e.kind,
            'kind',
            OpmlParseErrorKind.notOpml,
          ),
        ),
      );
    });

    test('rejects XML that is not OPML', () {
      for (final name in ['not_opml_rss.xml', 'no_body.opml']) {
        expect(
          () => parseOpml(fixture(name)),
          throwsA(
            isA<OpmlParseException>().having(
              (e) => e.kind,
              'kind',
              OpmlParseErrorKind.notOpml,
            ),
          ),
          reason: name,
        );
      }
    });

    test('rejects an empty file', () {
      expect(() => parseOpml(const []), throwsA(isA<OpmlParseException>()));
    });

    test('rejects files over 20 MB, accepts exactly 20 MB', () {
      final head = utf8.encode('<opml><body>');
      final tail = utf8.encode('</body></opml>');
      List<int> padded(int total) => [
        ...head,
        ...List.filled(total - head.length - tail.length, 0x20),
        ...tail,
      ];
      expect(opmlMaxBytes, 20 * 1024 * 1024);
      expect(parseOpml(padded(opmlMaxBytes)), isEmpty);
      expect(
        () => parseOpml(padded(opmlMaxBytes + 1)),
        throwsA(
          isA<OpmlParseException>().having(
            (e) => e.kind,
            'kind',
            OpmlParseErrorKind.tooLarge,
          ),
        ),
      );
    });
  });
}
