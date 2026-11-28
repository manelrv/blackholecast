import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';

/// T1 of `odd/tasks/unified-search.md`: the episode index follows every write
/// of the episodes of a subscribed podcast, in the same transaction.
void main() {
  final feed = Uri.parse('https://a.example.com/feed');
  const key = 'https://a.example.com/feed';

  late AppDatabase db;
  late DriftPodcastRepository repository;
  late String body;
  late DateTime now;

  String xml(List<(String guid, String title, String notes)> items) =>
      '<?xml version="1.0"?><rss version="2.0"><channel><title>Show</title>'
      '${[for (final (g, t, n) in items) '<item><title>$t</title><guid>$g</guid>'
            '<description><![CDATA[$n]]></description>'
            '<enclosure url="https://cdn.example.com/$g.mp3" type="audio/mpeg"/></item>'].join()}'
      '</channel></rss>';

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 3, 1, 12);
    body = xml([]);
    repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient(
          (_) async => http.Response(
            body,
            200,
            headers: {'content-type': 'application/rss+xml'},
          ),
        ),
        userAgent: 'test',
      ),
      clock: () => now,
      credentialStore: FakeCredentialStore(),
    );
  });
  tearDown(() => db.close());

  Future<Map<String, (String, String)>> index([String feedUrl = key]) async {
    final rows = await db
        .customSelect(
          'SELECT guid, title, notes FROM episode_search WHERE feed_url = ?',
          variables: [Variable.withString(feedUrl)],
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('guid'): (
          r.read<String>('title'),
          r.read<String>('notes'),
        ),
    };
  }

  Future<void> refresh() async {
    now = now.add(const Duration(minutes: 1));
    await repository.refresh(feed);
  }

  test(
    'subscribe indexes every episode with its notes as plain text',
    () async {
      body = xml([
        ('g1', 'Uno', '<p>Hola <b>mundo</b></p>'),
        ('g2', 'Dos', 'Sin etiquetas'),
      ]);
      await repository.subscribe(feed);
      expect(await index(), {
        'g1': ('Uno', 'Hola mundo'),
        'g2': ('Dos', 'Sin etiquetas'),
      });
    },
  );

  test('a refresh adds, updates and removes rows', () async {
    body = xml([('g1', 'Uno', 'a'), ('g2', 'Dos', 'b')]);
    await repository.subscribe(feed);
    body = xml([('g2', 'Dos bis', '<i>nuevo</i>'), ('g3', 'Tres', 'c')]);
    await refresh();
    expect(await index(), {'g2': ('Dos bis', 'nuevo'), 'g3': ('Tres', 'c')});
  });

  test('an episode the feed dropped but the app keeps (started) stays '
      'indexed; a plain dropped one goes', () async {
    body = xml([('g1', 'Uno', 'a'), ('g2', 'Dos', 'b')]);
    await repository.subscribe(feed);
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: key,
            guid: 'g1',
            positionMs: const Value(5000),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );
    body = xml([('g3', 'Tres', 'c')]);
    await refresh();
    expect((await index()).keys.toSet(), {'g1', 'g3'});
  });

  test('a refresh of one feed leaves the rows of another alone', () async {
    final other = Uri.parse('https://b.example.com/feed');
    body = xml([('g1', 'Uno', 'a')]);
    await repository.subscribe(feed);
    await repository.subscribe(other);
    body = xml([('g9', 'Nueve', 'z')]);
    await refresh();
    expect((await index('https://b.example.com/feed')).keys, ['g1']);
    expect((await index()).keys, ['g9']);
  });

  test(
    'unsubscribe removes the rows; subscribing again brings them back',
    () async {
      body = xml([('g1', 'Uno', 'a')]);
      await repository.subscribe(feed);
      await repository.unsubscribe(feed);
      expect(await index(), isEmpty);
      // The episodes stay stored (tombstone), only the index is emptied.
      expect(await db.select(db.episodes).get(), hasLength(1));
      await repository.subscribe(feed);
      expect((await index()).keys, ['g1']);
    },
  );

  test('an unsubscribe of one feed leaves the other indexed', () async {
    final other = Uri.parse('https://b.example.com/feed');
    body = xml([('g1', 'Uno', 'a')]);
    await repository.subscribe(feed);
    await repository.subscribe(other);
    await repository.unsubscribe(feed);
    expect(await index(), isEmpty);
    expect((await index('https://b.example.com/feed')).keys, ['g1']);
  });
}
