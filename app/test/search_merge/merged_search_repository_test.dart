import 'dart:async';

import 'package:blackholecast/data/search/merged_search_repository.dart';
import 'package:blackholecast/domain/search_repository.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fake implements SearchRepository {
  _Fake(this._answer);
  final Future<List<SearchResult>> Function() _answer;
  int calls = 0;

  @override
  Future<List<SearchResult>> search(String query, {int limit = 20}) {
    calls++;
    return _answer();
  }
}

SearchResult hit(
  String title,
  String feed, {
  String? author,
  SearchSource source = SearchSource.server,
}) => SearchResult(
  feedUrl: Uri.parse(feed),
  title: title,
  author: author,
  source: source,
);

SearchResult pi(String title, String feed, {String? author}) =>
    hit(title, feed, author: author);
SearchResult it(String title, String feed, {String? author}) =>
    hit(title, feed, author: author, source: SearchSource.itunes);

Future<List<SearchResult>> Function() ok(List<SearchResult> r) =>
    () async => r;
Future<List<SearchResult>> Function() fails(Object e) =>
    () async => throw e;
Future<List<SearchResult>> hangs() => Completer<List<SearchResult>>().future;

MergedSearchRepository merged(
  Future<List<SearchResult>> Function()? server,
  Future<List<SearchResult>> Function() itunes, {
  Duration deadline = const Duration(milliseconds: 30),
}) => MergedSearchRepository(
  primary: server == null ? null : _Fake(server),
  secondary: _Fake(itunes),
  deadline: deadline,
);

Matcher kind(SearchErrorKind k) =>
    isA<SearchException>().having((e) => e.kind, 'kind', k);

void main() {
  test('a show only iTunes has appears', () async {
    final r = await merged(
      ok([pi('Other', 'https://a.test/o.xml')]),
      ok([it('La escóbula de la brújula', 'https://b.test/e.xml')]),
    ).search('escobula');
    expect(r.map((e) => e.title), ['Other', 'La escóbula de la brújula']);
    expect(r.last.source, SearchSource.itunes);
  });

  test('the same feed in both is listed once', () async {
    final r = await merged(
      ok([pi('Show', 'https://A.test/s.xml')]),
      ok([it('Show', 'https://a.test:443/s.xml#x')]),
    ).search('s');
    expect(r, hasLength(1));
    expect(r.single.alternateFeedUrls, isEmpty);
  });

  test('same show, different feeds: one result keeps both, PI first', () async {
    final r = await merged(
      ok([
        pi('Memorias de un tambor', 'https://old.test/f.xml', author: 'Ana'),
      ]),
      ok([
        it(
          'Memorias de un Tambor',
          'https://rss.libsyn.com/shows/89874/destinations/444979.xml',
          author: 'ANA',
        ),
      ]),
    ).search('tambor');
    expect(r, hasLength(1));
    expect(r.single.source, SearchSource.server);
    expect(r.single.candidateFeedUrls.map((u) => u.toString()), [
      'https://old.test/f.xml',
      'https://rss.libsyn.com/shows/89874/destinations/444979.xml',
    ]);
  });

  test('folded title matches across accents; other author does not', () async {
    final r = await merged(
      ok([
        pi('La brújula', 'https://a.test/1.xml', author: 'Ana'),
        pi('Crónica', 'https://a.test/2.xml', author: 'Ana'),
      ]),
      ok([
        it('La brujula', 'https://b.test/1.xml'),
        it('Cronica', 'https://b.test/2.xml', author: 'Luis'),
      ]),
    ).search('x');
    expect(r.map((e) => e.candidateFeedUrls.length), [2, 1, 1]);
  });

  test('fills missing fields from iTunes', () async {
    final r = await merged(
      ok([pi('Show', 'https://a.test/s.xml')]),
      ok([
        SearchResult(
          feedUrl: Uri.parse('https://b.test/s.xml'),
          title: 'Show',
          author: 'Ana',
          imageUrl: Uri.parse('https://b.test/c.jpg'),
          source: SearchSource.itunes,
        ),
      ]),
    ).search('s');
    expect(r.single.author, 'Ana');
    expect(r.single.imageUrl.toString(), 'https://b.test/c.jpg');
  });

  test('order interleaves the directories, Podcast Index first', () async {
    final r = await merged(
      ok([pi('P0', 'https://a.test/0'), pi('P1', 'https://a.test/1')]),
      ok([it('I0', 'https://b.test/0'), it('I1', 'https://b.test/1')]),
    ).search('x');
    expect(r.map((e) => e.title), ['P0', 'I0', 'P1', 'I1']);
  });

  test('a show found by both sits at its better rank', () async {
    final r = await merged(
      ok([pi('P0', 'https://a.test/0'), pi('Both', 'https://a.test/b')]),
      ok([it('Both', 'https://b.test/b'), it('I1', 'https://b.test/1')]),
    ).search('x');
    expect(r.map((e) => e.title), ['P0', 'Both', 'I1']);
  });

  test('the limit caps the merged list', () async {
    final r = await merged(
      ok([pi('P0', 'https://a.test/0'), pi('P1', 'https://a.test/1')]),
      ok([it('I0', 'https://b.test/0')]),
    ).search('x', limit: 2);
    expect(r.map((e) => e.title), ['P0', 'I0']);
  });

  test('a hanging server does not block iTunes beyond its deadline', () async {
    final r = await merged(
      hangs,
      ok([it('I', 'https://b.test/i')]),
    ).search('x');
    expect(r.single.title, 'I');
  });

  test('a hanging iTunes does not block the server', () async {
    final r = await merged(
      ok([pi('P', 'https://a.test/p')]),
      hangs,
    ).search('x');
    expect(r.single.title, 'P');
  });

  test(
    'a failing server leaves iTunes; a failing iTunes leaves the server',
    () async {
      const boom = SearchException(SearchErrorKind.unavailable, 'x');
      expect(
        (await merged(
          fails(boom),
          ok([it('I', 'https://b.test/i')]),
        ).search('x')).single.title,
        'I',
      );
      expect(
        (await merged(
          ok([pi('P', 'https://a.test/p')]),
          fails(boom),
        ).search('x')).single.title,
        'P',
      );
    },
  );

  test('not configured: iTunes only, server not asked', () async {
    final r = await merged(null, ok([it('I', 'https://b.test/i')])).search('x');
    expect(r.single.title, 'I');
  });

  test('both fail: the iTunes error surfaces', () async {
    await expectLater(
      merged(
        fails(const SearchException(SearchErrorKind.unavailable, 'x')),
        fails(const SearchException(SearchErrorKind.network, 'x')),
      ).search('x'),
      throwsA(kind(SearchErrorKind.network)),
    );
  });

  test('both hang: a timeout surfaces', () async {
    await expectLater(
      merged(hangs, hangs).search('x'),
      throwsA(kind(SearchErrorKind.timeout)),
    );
  });

  test('a rejected query from the server surfaces', () async {
    await expectLater(
      merged(
        fails(const SearchException(SearchErrorKind.invalidQuery, 'x')),
        ok([it('I', 'https://b.test/i')]),
      ).search('x'),
      throwsA(kind(SearchErrorKind.invalidQuery)),
    );
  });
}
