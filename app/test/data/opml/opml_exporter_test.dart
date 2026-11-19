import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/opml/opml_exporter.dart';
import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

Podcast podcast(String title, String feed, {String? link}) => Podcast(
  feedUrl: Uri.parse(feed),
  title: title,
  link: link == null ? null : Uri.parse(link),
);

final now = DateTime.utc(2026, 3, 3, 9, 30);

void main() {
  group('buildOpml', () {
    test('matches the golden file, sorted by title', () {
      final opml = buildOpml([
        podcast(
          'Zeta & Co',
          'https://z.example.com/feed?token=abc&uid=1',
          link: 'https://z.example.com/about',
        ),
        podcast('alpha show', 'https://a.example.com/feed.xml'),
        podcast(
          'Beta <Live',
          'http://b.example.com/rss',
          link: 'http://b.example.com/',
        ),
      ], now: now);
      expect(
        opml,
        File('test/fixtures/opml/export_golden.opml').readAsStringSync(),
      );
    });

    test('an empty library gives a valid OPML without outlines', () {
      final opml = buildOpml(const [], now: now);
      expect(opml, contains('<body/>'));
      expect(parseOpml(utf8.encode(opml)), isEmpty);
    });

    test('writes dateCreated in UTC whatever the clock zone', () {
      final local = DateTime.parse('2026-12-31T23:59:58+05:00');
      expect(
        buildOpml(const [], now: local),
        contains('<dateCreated>Thu, 31 Dec 2026 18:59:58 GMT</dateCreated>'),
      );
    });
  });

  group('opmlFileName', () {
    test('is blackholecast-subscriptions-YYYY-MM-DD.opml', () {
      expect(
        opmlFileName(DateTime(2026, 3, 3, 23, 59)),
        'blackholecast-subscriptions-2026-03-03.opml',
      );
      expect(
        opmlFileName(DateTime(2026, 11, 19)),
        'blackholecast-subscriptions-2026-11-19.opml',
      );
    });
  });

  group('round trip (S6)', () {
    test('export then import yields the same subscriptions', () {
      final library = [
        podcast(
          'Orbit Notes',
          'https://orbit.example.com/feed.xml',
          link: 'https://orbit.example.com/',
        ),
        podcast('Tom & Jerry\'s "Hour"', 'https://tj.example.com/feed?a=1&b=2'),
        podcast('Café über Señor 🎧', 'http://cafe.example.com/rss'),
        podcast(
          'Members only',
          'https://members.example.com/f/9f8e?auth=Zm9v&uid=42',
        ),
        podcast('<Angle> brackets', 'https://angle.example.com/feed'),
      ];
      final feeds = parseOpml(utf8.encode(buildOpml(library, now: now)));
      expect(
        {for (final f in feeds) f.feedUrl: f.title},
        {for (final p in library) p.feedUrl: p.title},
      );
      expect(
        feeds.firstWhere((f) => f.title == 'Orbit Notes').htmlUrl,
        library[0].link,
      );
    });
  });
}
