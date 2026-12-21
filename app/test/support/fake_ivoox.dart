import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The id of the iVoox episode the fixtures describe (the one of the L28
/// spike) and of its podcast.
const ivooxFixtureAudioId = '185319262';
const ivooxFixturePodcastId = '13302';

/// The mirror feed of the fixture podcast, as FeedDiscovery maps it.
final ivooxFixtureFeed = Uri.parse(
  'https://feeds.ivoox.com/feed_fg_f1${ivooxFixturePodcastId}_filtro_1.xml',
);

/// The episode page of the fixture: only the structured data and links the
/// lookup reads, written for the tests.
String ivooxEpisodePage({bool partOfSeries = true}) =>
    '''
<html><head><title>Episode</title>
<script type="application/ld+json">
{"@context":"https://schema.org","@type":"PodcastEpisode",
 "name":"Fixture episode"${partOfSeries ? ''',
 "partOfSeries":{"@type":"PodcastSeries",
  "@id":"https://www.ivoox.com/fixture-podcast_sq_f1${ivooxFixturePodcastId}_1.html"}''' : ''}}
</script></head>
<body>
<a href="https://www.ivoox.com/related_sq_f11178419_1.html">related</a>
<a href="https://www.ivoox.com/other_sq_f11355645_1.html">related</a>
</body></html>
''';

/// A minimal feed: an unrelated item and, unless [withItem] is false, the
/// item of [ivooxFixtureAudioId]; found by [guid], or by the `_mf_<id>_` of
/// its enclosure when [guid] is something else.
String ivooxFeed({
  bool withItem = true,
  String guid = 'https://www.ivoox.com/$ivooxFixtureAudioId',
  String enclosure =
      'https://www.ivoox.com/fixture_mf_${ivooxFixtureAudioId}_feed_1.mp3',
}) =>
    '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel>
<title>Fixture podcast</title>
<link>https://www.ivoox.com/fixture-podcast_sq_f1${ivooxFixturePodcastId}_1.html</link>
<itunes:image href="https://img.example.com/podcast.jpg"/>
<item><title>Another episode</title><guid>https://www.ivoox.com/111111</guid>
<enclosure url="https://www.ivoox.com/other_mf_111111_feed_1.mp3" length="1" type="audio/mpeg"/></item>
${withItem ? '''
<item><title>Fixture episode title</title><guid>$guid</guid>
<enclosure url="$enclosure" length="1" type="audio/mpeg"/>
<itunes:image href="https://img.example.com/episode.jpg"/></item>''' : ''}
</channel></rss>
''';

/// An iVoox that answers from memory and records every request. The episode
/// page redirects (as the real one does), the podcast page has no `webFeed`.
class FakeIvoox {
  /// Status of the page (the episode page after its redirect).
  int pageStatus = 200;
  String page = ivooxEpisodePage();

  /// Status and body of the mirror feed.
  int feedStatus = 200;
  String feed = ivooxFeed();

  /// When set, every request fails with it.
  Object? failure;

  /// When set, requests wait for it (to look at the progress).
  Completer<void>? hold;

  final requests = <http.BaseRequest>[];

  late final http.Client client = MockClient.streaming((request, _) async {
    requests.add(request);
    await hold?.future;
    final error = failure;
    if (error != null) throw error;
    final url = request.url;
    http.StreamedResponse reply(
      int status,
      String body, {
      Map<String, String> headers = const {},
    }) => http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: headers,
      request: request,
    );
    if (url.host == 'www.ivoox.com' &&
        url.path == '/x_rf_${ivooxFixtureAudioId}_1.html') {
      return reply(
        302,
        '',
        headers: {
          'location': '/fixture-episode_rf_${ivooxFixtureAudioId}_1.html',
        },
      );
    }
    if (url.host == 'www.ivoox.com' &&
        url.path == '/fixture-episode_rf_${ivooxFixtureAudioId}_1.html') {
      return reply(pageStatus, page);
    }
    if (url.host == 'www.ivoox.com' &&
        url.path.endsWith('_sq_f1${ivooxFixturePodcastId}_1.html')) {
      // As the real page: it names the show's feed, here the mirror itself.
      return reply(
        200,
        '<script type="application/ld+json">'
        '{"webFeed":"$ivooxFixtureFeed"}</script>',
      );
    }
    if (url == ivooxFixtureFeed) return reply(feedStatus, feed);
    return reply(404, 'unexpected');
  });

  /// The URLs asked, in order.
  List<Uri> get urls => [for (final r in requests) r.url];
}
