import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';

const descriptions = [
  '<p>Hola <b>mundo</b></p><p>Segunda &amp; última</p>',
  'caf&eacute; &#233; &#xE9; &amp;aacute; — ñandú 日本語 🎧',
  '<ul><li>uno</li><li>dos</li></ul><br/>fin',
  '',
  'sin etiquetas',
];

/// S11, S8 of `odd/tasks/subscriptions-perf.md`: the plain text of the show
/// notes is prepared by the fetcher (off the UI isolate for a large feed);
/// the stored episodes, the index and the search results do not change.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  const key = 'https://a.example.com/feed';

  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  String xml(int copies) =>
      '<?xml version="1.0"?><rss version="2.0"><channel><title>Show</title>'
      '${[for (var c = 0; c < copies; c++)
        for (final (i, d) in descriptions.indexed) '<item><title>Ep $c-$i</title><guid>g$c-$i</guid><description><![CDATA[$d]]></description><enclosure url="https://cdn.example.com/$c-$i.mp3" type="audio/mpeg"/></item>'].join()}'
      '</channel></rss>';

  DriftPodcastRepository repositoryFor(FeedFetcher fetcher) =>
      DriftPodcastRepository(
        db,
        fetcher,
        clock: () => DateTime.utc(2026, 3, 1, 12),
        credentialStore: FakeCredentialStore(),
      );

  FeedFetcher fetcher(String body, int isolateMinBytes) => FeedFetcher(
    client: MockClient(
      (_) async => http.Response.bytes(
        utf8.encode(body),
        200,
        headers: {'content-type': 'application/rss+xml'},
      ),
    ),
    userAgent: 'test',
    isolateMinBytes: isolateMinBytes,
  );

  Future<List<String>> snapshot() async {
    final episodes = await db
        .customSelect('SELECT * FROM episodes ORDER BY feed_index')
        .get();
    final index = await db
        .customSelect('SELECT * FROM episode_search ORDER BY guid')
        .get();
    final hits = <String>[];
    for (final q in ['mundo', 'cafe', 'uno', 'nandu', '日本語', 'ultima']) {
      final rows = await db
          .customSelect(
            'SELECT guid FROM episode_search WHERE episode_search MATCH ? '
            'ORDER BY guid',
            variables: [Variable.withString(q)],
          )
          .get();
      hits.add('$q: ${[for (final r in rows) r.read<String>('guid')]}');
    }
    return [
      for (final r in episodes) r.data.toString(),
      for (final r in index) r.data.toString(),
      ...hits,
    ];
  }

  for (final copies in [1, 300]) {
    test('subscribe and refresh store the same rows and index in an isolate '
        'and in place ($copies x ${descriptions.length} episodes)', () async {
      final body = xml(copies);
      Future<List<String>> run(int min) async {
        await db.close();
        db = AppDatabase(NativeDatabase.memory());
        final repository = repositoryFor(fetcher(body, min));
        await repository.subscribe(feed);
        await repository.refresh(feed);
        final result = await snapshot();
        await db.close();
        return result;
      }

      final off = await run(0);
      final inl = await run(1 << 30);
      expect(off, inl);
      expect(off.where((l) => l.contains('Hola mundo')), isNotEmpty);
      final wanted = [for (var c = 0; c < copies; c++) 'g$c-0']..sort();
      expect(off.last, 'ultima: $wanted');
    });
  }

  test('prepared notes are what the index stores; a description without '
      'one is converted in place', () async {
    final repository = repositoryFor(_Prepared(xml(1)));
    await repository.subscribe(feed);
    final rows = await db
        .customSelect(
          'SELECT guid, notes FROM episode_search WHERE feed_url = ? '
          'ORDER BY guid',
          variables: [Variable.withString(key)],
        )
        .get();
    final notes = {
      for (final r in rows) r.read<String>('guid'): r.read<String>('notes'),
    };
    expect(notes['g0-0'], 'PREPARED');
    expect(notes['g0-4'], 'sin etiquetas');
    expect(notes['g0-3'], '');
  });

  test('a failed fetch keeps its type and stores nothing', () async {
    final repository = repositoryFor(fetcher('<html/>', 0));
    await expectLater(
      repository.subscribe(feed),
      throwsA(
        isA<FeedFetchException>().having(
          (e) => e.kind,
          'kind',
          FeedFetchErrorKind.notAFeed,
        ),
      ),
    );
    expect(await db.select(db.episodes).get(), isEmpty);
  });
}

/// A fetcher whose result carries prepared notes for one description.
class _Prepared extends FeedFetcher {
  _Prepared(this.body)
    : super(
        client: MockClient((_) async => http.Response('', 500)),
        userAgent: 'test',
      );

  final String body;

  @override
  Future<FeedFetchResult> fetch(
    Uri url, {
    FeedCredentials? credentials,
    FeedValidators? validators,
    int maxEpisodes = defaultEpisodeCap,
  }) async {
    final real = await FeedFetcher(
      client: MockClient(
        (_) async => http.Response.bytes(utf8.encode(body), 200),
      ),
      userAgent: 'test',
    ).fetch(url) as FeedUpdated;
    return FeedUpdated(
      podcast: real.podcast,
      validators: real.validators,
      bodyHash: real.bodyHash,
      searchNotes: {descriptions[0]: 'PREPARED'},
    );
  }
}
