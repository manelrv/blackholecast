import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_parser.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _url = Uri.parse('https://orbit.example.com/feed.xml');

/// An RSS feed with [count] items numbered 0..count-1. Item `i` is published
/// `dates(i)` (no date when null). [pad] makes each item that many bytes
/// longer.
String _feed(
  int count, {
  DateTime? Function(int i)? dates,
  int pad = 0,
  String rootExtra = '',
  String extraChannel = '',
  String Function(int i)? guid,
}) {
  final out = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<rss version="2.0" '
    'xmlns:it="http://www.itunes.com/dtds/podcast-1.0.dtd" $rootExtra>'
    '<channel><title>Orbit &amp; Notes</title>'
    '<it:author>Ana</it:author>$extraChannel\n',
  );
  final filler = pad == 0 ? '' : 'x' * pad;
  for (var i = 0; i < count; i++) {
    final date = dates == null
        ? DateTime.utc(2020).add(Duration(days: i))
        : dates(i);
    out.write(
      '<item><title>Episode $i é</title><guid>${guid == null ? 'g$i' : guid(i)}</guid>'
      '<enclosure url="https://cdn.example.com/$i.mp3" length="1" type="audio/mpeg"/>'
      '<it:duration>00:10:00</it:duration>'
      '${date == null ? '' : '<pubDate>${_rfc822(date)}</pubDate>'}'
      '<description><![CDATA[Notes $i $filler]]></description></item>\n',
    );
  }
  out.write('</channel></rss>');
  return out.toString();
}

String _rfc822(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]}, ${two(d.day)} ${months[d.month - 1]} '
      '${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} +0000';
}

/// A fetcher over a fake server that sends [body] in [chunkSize] byte chunks.
FeedFetcher _fetcher(
  List<int> body, {
  int maxBytes = 20 * 1024 * 1024,
  int chunkSize = 64 * 1024,
  int? contentLength,
  FeedParser parser = const FeedParser(),
  String? contentType,
}) {
  final client = MockClient.streaming((request, _) async {
    return http.StreamedResponse(
      Stream.fromIterable([
        for (var i = 0; i < body.length; i += chunkSize)
          body.sublist(
            i,
            i + chunkSize > body.length ? body.length : i + chunkSize,
          ),
      ]),
      200,
      contentLength: contentLength,
      headers: {'content-type': ?contentType},
      request: request,
    );
  });
  return FeedFetcher(
    client: client,
    userAgent: 'BlackholeCast/0.1.0',
    maxBytes: maxBytes,
    parser: parser,
  );
}

/// Throws when the whole document is parsed at once: the buffered path.
class _NoWholeParse extends FeedParser {
  const _NoWholeParse();

  @override
  Podcast parse(String xml, {required Uri feedUrl}) =>
      throw StateError('the whole feed was parsed at once');
}

String _describe(Podcast p) => [
  p.title,
  p.author,
  for (final e in p.episodes)
    [
      e.guid,
      e.title,
      e.description,
      e.enclosure.url,
      e.publishedAt,
      e.duration,
    ].join('|'),
].join('\n');

void main() {
  group('feeds over the size limit (S3, S4, S6)', () {
    test('a 25 MiB feed is read, newest 1.000 kept by date even when the feed '
        'is oldest first, and the whole body is hashed', () async {
      final body = utf8.encode(_feed(30000, pad: 700));
      expect(body.length, greaterThan(20 * 1024 * 1024));

      final result = await _fetcher(body).fetch(_url) as FeedUpdated;

      final podcast = result.podcast;
      expect(podcast.title, 'Orbit & Notes');
      expect(podcast.author, 'Ana');
      expect(podcast.episodes, hasLength(1000));
      // Oldest first in the feed: the newest are the last 1.000, kept in feed
      // order.
      expect(podcast.episodes.first.guid, 'g29000');
      expect(podcast.episodes.last.guid, 'g29999');
      expect(podcast.totalEpisodes, 30000);
      expect(podcast.episodeCap, 1000);
      expect(result.bodyHash, sha256.convert(body).toString());
      expect(result.searchNotes?.values, contains('Notes 29999 ${'x' * 700}'));
    });

    test('maxEpisodes picks the newest by date, not by position', () async {
      // Dates shuffled: item i is published on day (i * 7) % 50.
      final body = utf8.encode(
        _feed(
          50,
          dates: (i) => DateTime.utc(2024).add(Duration(days: (i * 7) % 50)),
        ),
      );
      final result = await _fetcher(
        body,
        maxBytes: 1000,
      ).fetch(_url, maxEpisodes: 10) as FeedUpdated;
      final kept = result.podcast.episodes;
      expect(kept, hasLength(10));
      expect(
        kept.map((e) => e.publishedAt!.difference(DateTime.utc(2024)).inDays),
        everyElement(greaterThanOrEqualTo(40)),
      );
      // Feed order is kept.
      final positions = kept
          .map((e) => int.parse(e.guid.substring(1)))
          .toList();
      expect(positions, [...positions]..sort());
      expect(result.podcast.totalEpisodes, 50);
    });

    test('episodes without a date count as the oldest', () async {
      final body = utf8.encode(
        _feed(20, dates: (i) => i.isEven ? null : DateTime.utc(2024, 1, i)),
      );
      final result = await _fetcher(
        body,
        maxBytes: 1000,
      ).fetch(_url, maxEpisodes: 10) as FeedUpdated;
      expect(
        result.podcast.episodes.map((e) => e.publishedAt),
        everyElement(isNotNull),
      );
    });

    test('a feed that fits the cap is kept whole and is not capped', () async {
      final body = utf8.encode(_feed(30));
      final result = await _fetcher(
        body,
        maxBytes: 1000,
      ).fetch(_url, maxEpisodes: 40) as FeedUpdated;
      expect(result.podcast.episodes, hasLength(30));
      expect(result.podcast.totalEpisodes, isNull);
      expect(result.podcast.episodeCap, isNull);
    });

    test('the same feed gives the same podcast streamed or whole', () async {
      final xml = _feed(
        40,
        rootExtra: 'xmlns:x="http://podcastindex.org/namespace/1.0"',
        extraChannel:
            '<x:funding url="https://pay.example.com">Help</x:funding>'
            '<it:category text="Comedy"/>',
        guid: (i) => i == 7 ? 'g3' : 'g$i',
      );
      final body = utf8.encode(xml);
      final whole = await _fetcher(body).fetch(_url) as FeedUpdated;
      final streamed = await _fetcher(
        body,
        maxBytes: 1000,
      ).fetch(_url, maxEpisodes: 100) as FeedUpdated;
      expect(_describe(streamed.podcast), _describe(whole.podcast));
      expect(streamed.podcast.fundingUrl, whole.podcast.fundingUrl);
      expect(streamed.podcast.categories, whole.podcast.categories);
      expect(streamed.bodyHash, whole.bodyHash);
      expect(streamed.searchNotes, whole.searchNotes);
    });

    test('a feed within the limit is parsed as before, whatever its item '
        'count', () async {
      final body = utf8.encode(_feed(1500));
      final result = await _fetcher(body).fetch(_url) as FeedUpdated;
      expect(result.podcast.episodes, hasLength(1500));
      expect(result.podcast.totalEpisodes, isNull);
    });

    test('a prefix declared on the root and tiny chunks that split tags and '
        'UTF-8 characters still parse', () async {
      final body = utf8.encode(
        _feed(
          12,
          rootExtra: 'xmlns:itx="http://www.itunes.com/dtds/podcast-1.0.dtd"',
        ),
      );
      final result = await _fetcher(
        body,
        maxBytes: 100,
        chunkSize: 7,
      ).fetch(_url) as FeedUpdated;
      expect(result.podcast.episodes, hasLength(12));
      expect(result.podcast.episodes.first.title, 'Episode 0 é');
      expect(
        result.podcast.episodes.first.duration,
        const Duration(minutes: 10),
      );
    });

    test(
      'Content-Length over the limit streams without buffering first',
      () async {
        final body = utf8.encode(_feed(5));
        final result = await _fetcher(
          body,
          maxBytes: body.length - 1,
          contentLength: body.length,
          parser: const _NoWholeParse(),
        ).fetch(_url) as FeedUpdated;
        expect(result.podcast.episodes, hasLength(5));
      },
    );

    test('latin-1 and BOM are honored while streaming', () async {
      final latin = latin1.encode(
        _feed(3).replaceFirst('UTF-8', 'ISO-8859-1').replaceAll('é', 'é'),
      );
      final a = await _fetcher(latin, maxBytes: 100).fetch(_url) as FeedUpdated;
      expect(a.podcast.episodes.first.title, 'Episode 0 é');
      final bom = [0xEF, 0xBB, 0xBF, ...utf8.encode(_feed(3))];
      final b = await _fetcher(bom, maxBytes: 100).fetch(_url) as FeedUpdated;
      expect(b.podcast.episodes, hasLength(3));
      expect(b.bodyHash, sha256.convert(bom).toString());
    });

    test('an oversized body that is not a feed is notAFeed', () async {
      for (final xml in [
        '<html><body>${'x' * 3000}</body></html>',
        _feed(30).substring(0, 2000),
      ]) {
        final fetch = _fetcher(utf8.encode(xml), maxBytes: 1000).fetch(_url);
        await expectLater(
          fetch,
          throwsA(
            isA<FeedFetchException>().having(
              (e) => e.kind,
              'kind',
              FeedFetchErrorKind.notAFeed,
            ),
          ),
        );
      }
    });

    test('a stream error while reading is a network error', () async {
      final client = MockClient.streaming((request, _) async {
        return http.StreamedResponse(
          () async* {
            yield utf8.encode(_feed(20).substring(0, 900));
            throw http.ClientException('reset');
          }(),
          200,
          request: request,
        );
      });
      final fetcher = FeedFetcher(
        client: client,
        userAgent: 'x',
        maxBytes: 500,
      );
      await expectLater(
        fetcher.fetch(_url),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.network,
          ),
        ),
      );
    });

    test('an endless oversized body stops when the timeout fires', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      var sent = 0;
      unawaited(() async {
        controller.add(utf8.encode('<rss><channel><title>T</title>'));
        while (!cancelled && sent < 100000) {
          controller.add(utf8.encode('<!-- ${'x' * 100} -->'));
          sent++;
          await Future<void>.delayed(Duration.zero);
        }
      }());
      final client = MockClient.streaming(
        (request, _) async =>
            http.StreamedResponse(controller.stream, 200, request: request),
      );
      final fetcher = FeedFetcher(
        client: client,
        userAgent: 'x',
        maxBytes: 250,
        timeout: const Duration(milliseconds: 100),
      );
      await expectLater(
        fetcher.fetch(_url),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.timeout,
          ),
        ),
      );
      expect(cancelled, isTrue);
    });

    test('a malformed oversized body whose stream then stalls is notAFeed at '
        'once, not a timeout', () async {
      final controller = StreamController<List<int>>();
      controller.add(utf8.encode('<html>${'x' * 300}</html>'));
      final client = MockClient.streaming(
        (request, _) async =>
            http.StreamedResponse(controller.stream, 200, request: request),
      );
      final fetcher = FeedFetcher(
        client: client,
        userAgent: 'x',
        maxBytes: 50,
        timeout: const Duration(seconds: 20),
      );
      final watch = Stopwatch()..start();
      await expectLater(
        fetcher.fetch(_url),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.notAFeed,
          ),
        ),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      unawaited(controller.close());
    });

    test('a timeout while the worker waits for the stream ends the fetch '
        'and releases the response', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      controller.add(utf8.encode('<rss><channel><title>T</title>${' ' * 200}'));
      final client = MockClient.streaming(
        (request, _) async =>
            http.StreamedResponse(controller.stream, 200, request: request),
      );
      final fetcher = FeedFetcher(
        client: client,
        userAgent: 'x',
        maxBytes: 50,
        timeout: const Duration(milliseconds: 300),
      );
      await expectLater(
        fetcher.fetch(_url),
        throwsA(
          isA<FeedFetchException>().having(
            (e) => e.kind,
            'kind',
            FeedFetchErrorKind.timeout,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(cancelled, isTrue);
    });
  });
}
