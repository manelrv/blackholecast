import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/feed/feed_page_finder.dart';
import 'package:blackholecast/data/local_files/ivoox_lookup.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import 'my_files_helpers.dart';
import 'my_files_menu_test.dart' show openMenu;

const _id = '987654321';
const _agent = 'BlackholeCast/0.1.1';
final _episode = Uri.parse('https://www.ivoox.com/x_rf_${_id}_1.html');
final _mirror = Uri.parse(
  'https://feeds.ivoox.com/feed_fg_f154321_filtro_1.xml',
);
final _show = Uri.parse('https://www.ivoox.com/podcast_sq_f154321_1.html');
final _own = Uri.parse('https://show.example.org/rss');
final _outside = Uri.parse('https://outside.example.org/metadata/$_id');

const _page = '''
<script type="application/ld+json">
{"@type":"PodcastEpisode","partOfSeries":
  {"@id":"https://www.ivoox.com/probe_sq_f154321_1.html#podcast"}}
</script>
''';

String _item(String title, String guid, String url, int year) =>
    '''
<item><title>$title</title><guid>$guid</guid>
<pubDate>${HttpDate.format(DateTime.utc(year))}</pubDate>
<enclosure url="$url" type="audio/mpeg" length="1"/></item>
''';
String _rss(String items) =>
    '<rss version="2.0"><channel><title>Probe show</title>$items</channel></rss>';
final _target = _item(
  'Probe episode',
  'https://www.ivoox.com/$_id',
  'https://audio.ivoox.com/probe_mf_${_id}_1.mp3',
  2000,
);

http.Response _reply(Uri url, {int showStatus = 200, String? xml}) {
  if (url == _episode) return http.Response(_page, 200);
  if (url == _mirror) return http.Response(xml ?? _rss(_target), 200);
  if (url == _show) {
    return http.Response(
      '<script type="application/ld+json">{"webFeed":"$_own"}</script>',
      showStatus,
    );
  }
  return http.Response('', 404);
}

IvooxLookup _lookup(
  http.Client client, {
  Duration timeout = const Duration(seconds: 20),
  int maxBytes = 20 * 1024 * 1024,
}) => IvooxLookup(
  pages: FeedPageFinder(client: client, userAgent: _agent, timeout: timeout),
  feeds: FeedFetcher(
    client: client,
    userAgent: _agent,
    maxBytes: maxBytes,
    httpsHosts: IvooxLookup.feedHosts,
  ),
);

Matcher _fails(IvooxLookupFailure failure) => throwsA(
  isA<IvooxLookupException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  for (final (blocked, prefix) in [
    (_episode, [_episode]),
    (_mirror, [_episode, _mirror]),
    (_show, [_episode, _mirror, _show]),
  ]) {
    test('S16 never sends an off-host redirect from $blocked', () async {
      final requests = <Uri>[];
      final client = MockClient((r) async {
        requests.add(r.url);
        expect(r.headers['User-Agent'], _agent);
        expect(r.headers['Cookie'], isNull);
        expect(r.headers['Authorization'], isNull);
        if (r.url == blocked) {
          return http.Response('', 302, headers: {'location': '$_outside'});
        }
        return _reply(r.url);
      });
      addTearDown(client.close);
      try {
        await _lookup(client).lookup(_id);
      } on IvooxLookupException {
        // The metadata request may fail; the optional follow check may fall back.
      }
      expect(requests, prefix);
    });
  }

  test('S16 timeout cannot send a late redirect', () async {
    final requests = <Uri>[];
    final pending = Completer<http.Response>();
    final canonical = _episode.replace(path: '/canonical_rf_${_id}_1.html');
    final client = MockClient((r) async {
      requests.add(r.url);
      if (r.url == _episode) return pending.future;
      return http.Response(_page, 200);
    });
    addTearDown(client.close);
    await expectLater(
      _lookup(client, timeout: const Duration(milliseconds: 10)).lookup(_id),
      _fails(IvooxLookupFailure.network),
    );
    pending.complete(
      http.Response('', 302, headers: {'location': '$canonical'}),
    );
    await Future<void>.delayed(Duration.zero);
    expect(requests, [_episode]);
  });

  test(
    'S16 streaming cap drops an old exact match, not a near match',
    () async {
      final requests = <Uri>[];
      final xml = _rss(
        _target +
            List.generate(
              1000,
              (i) => _item(
                'Decoy $i',
                'https://outside.example.org/$_id?item=$i',
                'https://outside.example.org/probe_mf_${_id}_$i.mp3',
                2020,
              ),
            ).join(),
      );
      final client = MockClient((r) async {
        requests.add(r.url);
        return _reply(r.url, xml: xml);
      });
      addTearDown(client.close);
      await expectLater(
        _lookup(client, maxBytes: 512).lookup(_id),
        _fails(IvooxLookupFailure.notFound),
      );
      expect(requests, [_episode, _mirror]);
    },
  );

  for (final (status, ownTitle) in [
    (200, 'Probe show'),
    (503, 'Probe show'),
    (503, 'Probe show – official'),
  ]) {
    testWidgets('S16 own feed already followed: $status / $ownTitle', (
      tester,
    ) async {
      final requests = <Uri>[];
      final client = MockClient((r) async {
        requests.add(r.url);
        return _reply(r.url, showStatus: status);
      });
      addTearDown(client.close);
      final repo = FakePodcastRepository([
        Podcast(feedUrl: _own, title: ownTitle),
      ]);
      await openMyFiles(
        tester,
        library: FakeLocalFileLibrary([
          localFileOf(
            'a',
            originalName: 'private-ivoox$_id.mp3',
            titleFinal: false,
          ),
        ]),
        repository: repo,
        overrides: [httpClientProvider.overrideWithValue(client)],
      );
      await openMenu(tester, 'a');
      expect(requests, isEmpty);
      await tester.tap(find.text(l10n.myFilesLookUpIvoox));
      await tester.pumpAndSettle();
      expect(requests, [_episode, _mirror, _show]);
      expect(find.text(l10n.myFilesLookupFoundTitle), findsOneWidget);
      expect(find.text(l10n.myFilesLookupFollow('Probe show')), findsNothing);
      expect(repo.subscribeCalls, isEmpty);
    });
  }

  Future<FakePodcastRepository> lookUpWith(
    WidgetTester tester,
    String Function(Uri url) show, {
    List<Podcast> followed = const [],
  }) async {
    final client = MockClient((r) async {
      if (r.url == _show) return http.Response(show(r.url), 200);
      return _reply(r.url);
    });
    addTearDown(client.close);
    final repo = FakePodcastRepository(followed);
    await openMyFiles(
      tester,
      library: FakeLocalFileLibrary([
        localFileOf(
          'a',
          originalName: 'private-ivoox$_id.mp3',
          titleFinal: false,
        ),
      ]),
      repository: repo,
      overrides: [httpClientProvider.overrideWithValue(client)],
    );
    await openMenu(tester, 'a');
    await tester.tap(find.text(l10n.myFilesLookUpIvoox));
    await tester.pumpAndSettle();
    expect(find.text(l10n.myFilesLookupFoundTitle), findsOneWidget);
    return repo;
  }

  testWidgets('S16 an earlier mirror does not hide an already-followed feed', (
    tester,
  ) async {
    final repo = await lookUpWith(
      tester,
      (_) =>
          '<script type="application/ld+json">{"webFeed":"$_mirror"}</script>'
          '<script type="application/ld+json">{"webFeed":"$_own"}</script>',
      followed: [Podcast(feedUrl: _own, title: 'Probe show')],
    );
    expect(find.text(l10n.myFilesLookupFollow('Probe show')), findsNothing);
    expect(repo.subscribeCalls, isEmpty);
  });

  testWidgets('S16 a show page without a webFeed gives no Follow offer', (
    tester,
  ) async {
    final repo = await lookUpWith(tester, (_) => '<html></html>');
    expect(find.text(l10n.myFilesLookupFollow('Probe show')), findsNothing);
    expect(repo.subscribeCalls, isEmpty);
  });

  testWidgets('S16 a confirmed show that is not followed is offered', (
    tester,
  ) async {
    final repo = await lookUpWith(
      tester,
      (_) => '<script type="application/ld+json">{"webFeed":"$_own"}</script>',
      followed: [Podcast(feedUrl: _outside, title: 'Probe show')],
    );
    await tester.tap(find.text(l10n.myFilesLookupFollow('Probe show')));
    await tester.pumpAndSettle();
    expect(repo.subscribeCalls.map((c) => c.feedUrl), [_own]);
  });

  testWidgets('S16 an iVoox show whose own feed is the mirror is offered', (
    tester,
  ) async {
    final repo = await lookUpWith(
      tester,
      (_) =>
          '<script type="application/ld+json">{"webFeed":"$_mirror"}</script>',
    );
    await tester.tap(find.text(l10n.myFilesLookupFollow('Probe show')));
    await tester.pumpAndSettle();
    expect(repo.subscribeCalls.map((c) => c.feedUrl), [_mirror]);
  });

  testWidgets('S16 must not report failure after persisting metadata', (
    tester,
  ) async {
    final client = MockClient((r) async => _reply(r.url));
    addTearDown(client.close);
    final original = localFileOf(
      'a',
      originalName: 'private-ivoox$_id.mp3',
      titleFinal: false,
    );
    final library = FakeLocalFileLibrary([original]);
    await openMyFiles(
      tester,
      library: library,
      overrides: [
        httpClientProvider.overrideWithValue(client),
        subscriptionsProvider.overrideWith(
          (_) => Stream<List<Podcast>>.error(
            StateError('subscriptions unavailable'),
          ),
        ),
      ],
    );
    await openMenu(tester, 'a');
    await tester.tap(find.text(l10n.myFilesLookUpIvoox));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final row = (await library.get('a'))!;
    if (find.text(l10n.myFilesLookupFoundTitle).evaluate().isNotEmpty) {
      expect(row.title, 'Probe episode');
      expect(find.text(l10n.myFilesLookupFollow('Probe show')), findsNothing);
    } else {
      expect(find.text(l10n.myFilesActionFailed), findsOneWidget);
      expect(row, same(original));
    }
  });

  test('S16 never downgrades a redirect to http', () async {
    final requests = <Uri>[];
    final client = MockClient((r) async {
      requests.add(r.url);
      if (r.url == _episode) {
        return http.Response(
          '',
          302,
          headers: {
            'location': 'http://www.ivoox.com/canonical_rf_${_id}_1.html',
          },
        );
      }
      return _reply(r.url);
    });
    addTearDown(client.close);
    await expectLater(
      _lookup(client).lookup(_id),
      _fails(IvooxLookupFailure.network),
    );
    expect(requests, [_episode]);
  });

  test(
    'S16 follows a same-host https redirect (the real canonical page)',
    () async {
      final canonical = _episode.replace(path: '/canonical_rf_${_id}_1.html');
      final client = MockClient((r) async {
        if (r.url == _episode) {
          return http.Response('', 302, headers: {'location': '$canonical'});
        }
        if (r.url == canonical) return http.Response(_page, 200);
        return _reply(r.url);
      });
      addTearDown(client.close);
      final found = await _lookup(client).lookup(_id);
      expect(found.match.title, 'Probe episode');
    },
  );

  test(
    'PRESERVE the ordinary fetcher still follows a redirect off the host',
    () async {
      final moved = Uri.parse('https://elsewhere.example.org/feed.xml');
      final client = MockClient((r) async {
        if (r.url == _mirror) {
          return http.Response('', 301, headers: {'location': '$moved'});
        }
        return http.Response(_rss(_target), 200);
      });
      addTearDown(client.close);
      final result = await FeedFetcher(
        client: client,
        userAgent: _agent,
      ).fetch(_mirror);
      expect(result, isA<FeedUpdated>());
    },
  );
}
