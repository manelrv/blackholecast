import 'package:blackholecast/domain/discover_categories.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the ids are the podcast-namespace categories.json ones, each once, '
      'with no Kids & Family or Religion (D38)', () {
    expect(
      {for (final c in DiscoverRootCategory.values) c.name: c.id},
      {
        'History': 28,
        'Science': 67,
        'Society & Culture': 77,
        'Technology': 102,
        'Arts': 1,
        'Comedy': 16,
        'Sports': 86,
        'Education': 20,
        'Fiction': 26,
        'Government': 58,
        'Music': 53,
        'Business': 9,
        'Health & Fitness': 29,
        'Leisure': 42,
        'News': 55,
        'True Crime': 103,
        'TV & Film': 104,
      },
    );
    final ids = DiscoverRootCategory.values.map((c) => c.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    // Kids (36-41) and Religion & Spirituality (60-66) are in the server's
    // `notcat`.
    expect(
      ids.where((id) => (id >= 36 && id <= 41) || (id >= 60 && id <= 66)),
      isEmpty,
    );
  });

  group('matching the categories of a feed', () {
    test('by name, case-insensitive, and by the level before the dash', () {
      expect(DiscoverRootCategory.history.matchesAny(['History']), isTrue);
      expect(DiscoverRootCategory.arts.matchesAny(['Arts-Books']), isTrue);
      expect(
        DiscoverRootCategory.health.matchesAny(['health & fitness']),
        isTrue,
      );
      expect(DiscoverRootCategory.science.matchesAny(['History']), isFalse);
      expect(DiscoverRootCategory.news.matchesAny(const []), isFalse);
    });

    test('the user\'s categories come first, each group in the default '
        'order; nothing is lost', () {
      final all = DiscoverRootCategory.values;
      expect(discoverRootCategoriesFor(const []), all);
      final order = discoverRootCategoriesFor([
        ['Technology'],
        ['Arts-Books', 'Fiction'],
      ]);
      expect(order.take(3), [
        DiscoverRootCategory.technology,
        DiscoverRootCategory.arts,
        DiscoverRootCategory.fiction,
      ]);
      expect(order.toSet(), all.toSet());
      expect(order, hasLength(all.length));
    });
  });
}
