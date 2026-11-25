import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/recent_searches.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('withRecentSearch', () {
    test('puts the query first and keeps the others in order', () {
      expect(withRecentSearch(['b', 'a'], 'c'), ['c', 'b', 'a']);
    });

    test('trims the text', () {
      expect(withRecentSearch(const [], '  batman  '), ['batman']);
    });

    test('keeps at most five, dropping the oldest', () {
      var recents = <String>[];
      for (final q in ['1', '2', '3', '4', '5', '6']) {
        recents = withRecentSearch(recents, q);
      }
      expect(recents, ['6', '5', '4', '3', '2']);
      expect(maxRecentSearches, 5);
    });

    test('a repeat ignoring case moves up and takes the new spelling', () {
      expect(withRecentSearch(['b', 'Batman', 'a'], 'batMAN'), [
        'batMAN',
        'b',
        'a',
      ]);
    });

    test('empty text and URLs are never stored', () {
      const recents = ['a'];
      expect(withRecentSearch(recents, '   '), recents);
      for (final url in [
        'https://example.com/feed.xml?token=secret',
        'example.com/feed.xml',
        'feed://example.com/x',
        'example.com',
      ]) {
        expect(withRecentSearch(recents, url), recents, reason: url);
      }
    });

    test('a name with spaces or without dots is a search, not a URL', () {
      expect(withRecentSearch(const [], 'the daily. show'), [
        'the daily. show',
      ]);
      expect(withRecentSearch(const [], 'batman'), ['batman']);
    });
  });

  test('withoutRecentSearch removes one, ignoring case', () {
    expect(withoutRecentSearch(['b', 'A', 'c'], 'a'), ['b', 'c']);
    expect(withoutRecentSearch(['b'], 'zzz'), ['b']);
  });

  test('the recent searches key is local: not one of the synced settings', () {
    expect(SyncedSettings.keys, isNot(contains(LocalSettings.recentSearches)));
    expect(LocalSettings.recentSearches, 'recent_searches');
  });
}
