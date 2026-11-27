import 'package:blackholecast/data/images/cover_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final thumb = CoverCacheManager.thumbnailKey('https://cdn.example.com/a.jpg');

  test('a thumbnail lasts at least 30 days, whatever the HTTP max-age', () {
    // A CDN answering max-age=3600 must not make the cover download again
    // every hour: the original is dropped, so there is no 304 to revalidate.
    expect(
      coverValidity(thumb, const Duration(hours: 1)),
      const Duration(days: 30),
    );
    expect(coverValidity(thumb, Duration.zero), const Duration(days: 30));
  });

  test('a longer HTTP max-age is kept', () {
    expect(
      coverValidity(thumb, const Duration(days: 90)),
      const Duration(days: 90),
    );
  });

  test(
    'an original kept as is (small or not resizable) gets the floor too',
    () {
      // ImageCacheManager stores covers at or below 600 px, or in a format it
      // cannot resize, under the plain URL: they must not expire hourly either.
      expect(
        coverValidity(
          'https://cdn.example.com/a.jpg',
          const Duration(hours: 1),
        ),
        const Duration(days: 30),
      );
    },
  );
}
