import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/domain/discover_ranking.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/ui/discover/discover_labels.dart';
import 'package:blackholecast/ui/shell/discover_panel.dart';
import 'package:flutter_test/flutter_test.dart';

/// Inbox I43: two directory listings of one feed (URLs that differ only in
/// case or the default port) are one podcast on the Discover shelves.
void main() {
  DiscoverPodcast listing(String url, String title) =>
      DiscoverPodcast(feedUrl: Uri.parse(url), title: title);

  final from = Podcast(
    feedUrl: Uri.parse('https://mine.test/feed'),
    title: 'Mine',
  );

  test('a feed listed twice is shown once, the first listing wins', () {
    final shown = unfollowedPodcasts([
      listing('https://shows.example.com/news.xml', 'News'),
      listing('https://SHOWS.example.com:443/news.xml', 'News again'),
      listing('https://other.example.com/feed', 'Other'),
    ], const {});
    expect([for (final p in shown) p.title], ['News', 'Other']);
  });

  test('For you shows a feed recommended twice once', () {
    final shown = unfollowedForYou([
      ForYouEntry(listing('https://a.test/f', 'A'), RecommendedBy(from)),
      ForYouEntry(
        listing('https://A.TEST:443/f', 'A again'),
        RecommendedBy(from),
      ),
    ], const {});
    expect([for (final e in shown) e.podcast.title], ['A']);
  });

  test('followed feeds are still left out', () {
    final shown = unfollowedPodcasts(
      [
        listing('https://SHOWS.example.com/news.xml', 'News'),
        listing('https://other.example.com/feed', 'Other'),
      ],
      {Uri.parse('https://shows.example.com/news.xml')},
    );
    expect([for (final p in shown) p.title], ['Other']);
  });

  test('the desktop panel shows a feed once across For you and Trending', () {
    final rows = DiscoverPanelRows.of(
      DiscoverState(
        forYou: [
          ForYouEntry(listing('https://a.test/f', 'A'), RecommendedBy(from)),
        ],
        trending: Cached([
          listing('https://A.test:443/f', 'A trending'),
          listing('https://b.test/f', 'B'),
          listing('https://B.TEST/f', 'B again'),
        ], DateTime.utc(2026)),
      ),
      const {},
    );
    expect([for (final p in rows.podcasts) p.title], ['A', 'B']);
  });
}
