import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discover_ranking.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_discover.dart';

/// "Para ti": trending and podroll candidates ranked on the device by the
/// categories and language they share with the subscriptions.
Podcast sub(String title, {String? language = 'es'}) => Podcast(
  feedUrl: Uri.parse('https://feeds.example.com/${title.toLowerCase()}.xml'),
  title: title,
  language: language,
);

void main() {
  final cafe = sub('Café');
  final categories = {
    cafe.feedUrl: ['History'],
  };

  test('a candidate sharing a category with a subscription is explained by '
      'it', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: categories,
      trending: [
        discoverPodcastOf('Hoy', categories: [history]),
        discoverPodcastOf('Física', categories: [science]),
      ],
      podroll: const [],
    );
    expect(out.map((e) => e.podcast.title), ['Hoy']);
    final reason = out.single.reason as BecauseYouFollow;
    expect(reason.followed.title, 'Café');
    expect(reason.categories, ['History']);
    expect(reason.language, 'es');
  });

  test('the language alone is never a reason', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: categories,
      trending: [
        discoverPodcastOf('Física', categories: [science]),
      ],
      podroll: const [],
    );
    expect(out, isEmpty);
  });

  test('the language is only named when it matches', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: categories,
      trending: [
        discoverPodcastOf(
          'History Cast',
          language: 'en',
          categories: [history],
        ),
      ],
      podroll: const [],
    );
    expect((out.single.reason as BecauseYouFollow).language, isNull);
  });

  test('the best matching subscription is the one named', () {
    final two = sub('Dos');
    final out = rankForYou(
      subscriptions: [cafe, two],
      categoriesByFeed: {
        cafe.feedUrl: ['History'],
        two.feedUrl: ['History', 'Science'],
      },
      trending: [
        discoverPodcastOf('Mix', categories: [history, science]),
      ],
      podroll: const [],
    );
    final reason = out.single.reason as BecauseYouFollow;
    expect(reason.followed.title, 'Dos');
    expect(reason.categories, ['History', 'Science']);
  });

  test('followed podcasts are never suggested', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: categories,
      trending: [
        DiscoverPodcast(
          feedUrl: Uri.parse('HTTPS://feeds.example.com/café.xml'),
          title: 'Café again',
          categories: [history],
        ),
        discoverPodcastOf('Hoy', categories: [history]),
      ],
      podroll: const [],
    );
    expect(out.map((e) => e.podcast.title), ['Hoy']);
  });

  test('a podroll recommendation says who recommends it, comes first and '
      'needs no category match', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: categories,
      trending: [
        discoverPodcastOf('Hoy', categories: [history], score: 90),
      ],
      podroll: [
        PodrollCandidate(
          from: cafe,
          podcast: discoverPodcastOf('Veus', categories: [science]),
        ),
      ],
    );
    expect(out.map((e) => e.podcast.title), ['Veus', 'Hoy']);
    expect((out.first.reason as RecommendedBy).from.title, 'Café');
  });

  test('a podcast both trending and recommended is listed once, as '
      'recommended', () {
    final hoy = discoverPodcastOf('Hoy', categories: [history]);
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: categories,
      trending: [hoy],
      podroll: [PodrollCandidate(from: cafe, podcast: hoy)],
    );
    expect(out, hasLength(1));
    expect(out.single.reason, isA<RecommendedBy>());
  });

  test('more shared categories rank first, then the trend score; at most '
      'the limit', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: {
        cafe.feedUrl: ['History', 'Science'],
      },
      trending: [
        discoverPodcastOf('A', categories: [history], score: 90),
        discoverPodcastOf('B', categories: [history, science], score: 1),
        discoverPodcastOf('C', categories: [history], score: 95),
      ],
      podroll: const [],
      limit: 2,
    );
    expect(out.map((e) => e.podcast.title), ['B', 'C']);
  });

  test('subcategories match by their parts (Arts-Books and Books)', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: {
        cafe.feedUrl: ['Books'],
      },
      trending: [
        discoverPodcastOf(
          'Lecturas',
          categories: [const DiscoverCategory(3, 'Arts-Books')],
        ),
      ],
      podroll: const [],
    );
    expect(out.single.podcast.title, 'Lecturas');
  });

  test('a feed name with & matches the directory name by its parts', () {
    final out = rankForYou(
      subscriptions: [cafe],
      categoriesByFeed: {
        cafe.feedUrl: ['Society & Culture'],
      },
      trending: [
        discoverPodcastOf(
          'Gente',
          categories: [const DiscoverCategory(4, 'Society-Culture')],
        ),
      ],
      podroll: const [],
    );
    expect(out.single.podcast.title, 'Gente');
    expect((out.single.reason as BecauseYouFollow).categories, [
      'Society & Culture',
    ]);
  });

  test('without subscriptions only a podroll could rank, and there is '
      'none', () {
    expect(
      rankForYou(
        subscriptions: const [],
        categoriesByFeed: const {},
        trending: [
          discoverPodcastOf('Hoy', categories: [history]),
        ],
        podroll: const [],
      ),
      isEmpty,
    );
  });
}
