import 'dart:io';

import 'package:blackholecast/domain/feed_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

String _fixture(String name) =>
    File('test/fixtures/pages/$name').readAsStringSync();

final _megalomania = Uri.parse(
  'https://feeds.ivoox.com/feed_fg_f11277629_filtro_1.xml',
);

void main() {
  group('known iVoox podcast pages', () {
    for (final (url, id) in [
      ('https://www.ivoox.com/podcast-example_sq_f11277629_1.html', '1277629'),
      (
        'https://www.ivoox.com/en/podcast-example_sq_f11277629_1.html',
        '1277629',
      ),
      (
        'https://www.ivoox.com/es/podcast-example_sq_f1150250_1.html?utm=x#top',
        '150250',
      ),
      ('http://ivoox.com/podcast-example_sq_f11277629_1.html', '1277629'),
    ]) {
      test(url, () {
        expect(
          FeedDiscovery.knownFeed(Uri.parse(url)),
          Uri.parse('https://feeds.ivoox.com/feed_fg_f1${id}_filtro_1.xml'),
        );
      });
    }

    test('a go.ivoox.com short link to a podcast is known', () {
      for (final url in [
        'https://go.ivoox.com/sq/2823128',
        'https://go.ivoox.com/sq/2823128/',
        'http://go.ivoox.com/sq/2823128?utm_source=x',
      ]) {
        expect(
          FeedDiscovery.knownFeed(Uri.parse(url)),
          Uri.parse('https://feeds.ivoox.com/feed_fg_f12823128_filtro_1.xml'),
          reason: url,
        );
        expect(FeedDiscovery.ivooxPodcastId(Uri.parse(url)), '2823128');
      }
      expect(
        FeedDiscovery.knownFeed(Uri.parse('https://go.ivoox.com/rf/2823128')),
        isNull,
      );
      expect(
        FeedDiscovery.knownFeed(Uri.parse('https://example.com/sq/2823128')),
        isNull,
      );
    });

    test('an iVoox podcast page reached by a redirect names its feed', () {
      expect(
        FeedDiscovery.fromHtml(
          Uri.parse(
            'https://www.ivoox.com/podcast-rural-sonic-inferno_sq_f12823128_1.html?utm_source=shortlink_go',
          ),
          '<html><head><title>Rural Sonic Inferno</title></head></html>',
        ),
        [Uri.parse('https://feeds.ivoox.com/feed_fg_f12823128_filtro_1.xml')],
      );
    });

    test('other hosts and other iVoox pages are not known', () {
      expect(
        FeedDiscovery.knownFeed(
          Uri.parse('https://example.com/podcast_sq_f11277629_1.html'),
        ),
        isNull,
      );
      expect(
        FeedDiscovery.knownFeed(
          Uri.parse('https://www.ivoox.com/ep_rf_183353233_1.html'),
        ),
        isNull,
      );
      expect(
        FeedDiscovery.knownFeed(Uri.parse('https://www.ivoox.com/')),
        isNull,
      );
    });
  });

  group('iVoox episode pages', () {
    final page = Uri.parse(
      'https://www.ivoox.com/episode-362-audios-mp3_rf_183353233_1.html',
    );

    test('are recognised, with a language prefix too', () {
      expect(FeedDiscovery.isIvooxEpisode(page), isTrue);
      expect(
        FeedDiscovery.isIvooxEpisode(
          Uri.parse('https://www.ivoox.com/en/e_rf_1_1.html?x=1'),
        ),
        isTrue,
      );
      expect(
        FeedDiscovery.isIvooxEpisode(
          Uri.parse('https://example.com/e_rf_1_1.html'),
        ),
        isFalse,
      );
    });

    test(
      "use the episode's own podcast (structured data), not related ones",
      () {
        expect(FeedDiscovery.fromHtml(page, _fixture('ivoox_episode.html')), [
          _megalomania,
        ]);
      },
    );

    test('fall back to the breadcrumb when the episode has no series', () {
      expect(
        FeedDiscovery.fromHtml(page, _fixture('ivoox_episode_no_jsonld.html')),
        [_megalomania],
      );
    });

    test(
      'with no structured data find nothing (never guess a related one)',
      () {
        const html =
            '<a href="/podcast-related_sq_f11178419_1.html">Related</a>';
        expect(FeedDiscovery.fromHtml(page, html), isEmpty);
      },
    );

    test('ignore malformed JSON-LD', () {
      const html =
          '<script type="application/ld+json">{oops</script>'
          '<a href="/p_sq_f11178419_1.html">x</a>';
      expect(FeedDiscovery.fromHtml(page, html), isEmpty);
    });
  });

  group('autodiscovery', () {
    final page = Uri.parse('https://blog.example.org/posts/hello');

    test(
      'reads RSS and Atom links, resolves relative hrefs, skips comments',
      () {
        expect(
          FeedDiscovery.fromHtml(page, _fixture('blog_autodiscovery.html')),
          [
            Uri.parse('https://blog.example.org/feed.xml'),
            Uri.parse('https://blog.example.org/atom.xml'),
          ],
        );
      },
    );

    test('a single feed gives one URL', () {
      const html =
          '<link rel="alternate" type="application/rss+xml" href="../rss">';
      expect(FeedDiscovery.fromHtml(page, html), [
        Uri.parse('https://blog.example.org/rss'),
      ]);
    });

    test('accepts rel tokens, upper case and a type with parameters', () {
      const html =
          '<LINK REL="Alternate home" TYPE="application/RSS+xml; charset=utf-8" '
          'HREF="//cdn.example.net/f.xml?a=1&amp;b=2">';
      expect(FeedDiscovery.fromHtml(page, html), [
        Uri.parse('https://cdn.example.net/f.xml?a=1&b=2'),
      ]);
    });

    test('keeps a comments feed when it is the only one', () {
      const html =
          '<link rel="alternate" type="application/rss+xml" href="/comments.xml">';
      expect(FeedDiscovery.fromHtml(page, html), [
        Uri.parse('https://blog.example.org/comments.xml'),
      ]);
    });

    test('drops duplicates and non-http(s) hrefs', () {
      const html =
          '<link rel="alternate" type="application/rss+xml" href="/a.xml">'
          '<link rel="alternate" type="application/rss+xml" href="/a.xml#x">'
          '<link rel="alternate" type="application/rss+xml" href="javascript:x">'
          '<link rel="alternate" type="application/rss+xml" href="ftp://h/f.xml">';
      expect(FeedDiscovery.fromHtml(page, html), [
        Uri.parse('https://blog.example.org/a.xml'),
      ]);
    });

    test('a page without feed links gives none', () {
      expect(
        FeedDiscovery.fromHtml(
          page,
          '<link rel="stylesheet" href="/s.css"><link rel="alternate" '
          'hreflang="es" href="/es">',
        ),
        isEmpty,
      );
      expect(FeedDiscovery.fromHtml(page, ''), isEmpty);
    });

    test('an iVoox page other than podcast/episode uses autodiscovery', () {
      expect(
        FeedDiscovery.fromHtml(
          Uri.parse('https://www.ivoox.com/perfil-x_a8_podcaster_1_1.html'),
          '<a href="/p_sq_f11178419_1.html">x</a>',
        ),
        isEmpty,
      );
    });
  });

  group('iVoox ids and webFeed', () {
    test('ivooxPodcastId reads page and feed_fg URLs only', () {
      expect(
        FeedDiscovery.ivooxPodcastId(
          Uri.parse('https://www.ivoox.com/en/x_sq_f1169241_1.html?a=1'),
        ),
        '169241',
      );
      expect(
        FeedDiscovery.ivooxPodcastId(
          Uri.parse('https://feeds.ivoox.com/feed_fg_f1169241_filtro_1.xml'),
        ),
        '169241',
      );
      expect(
        FeedDiscovery.ivooxPodcastId(
          Uri.parse('https://example.com/feed_fg_f1169241_filtro_1.xml'),
        ),
        isNull,
      );
    });

    test('webFeed is the external JSON-LD webFeed, else null', () {
      expect(
        FeedDiscovery.webFeed(_fixture('ivoox_podcast_webfeed.html')),
        Uri.parse('https://example.com/d/playlist/abc/podcast.rss'),
      );
      expect(
        FeedDiscovery.webFeed(_fixture('ivoox_podcast_no_webfeed.html')),
        isNull,
      );
      expect(
        FeedDiscovery.webFeed(_fixture('ivoox_podcast_ivoox_webfeed.html')),
        isNull,
      );
    });
  });
}
