import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/new_episode.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const key = 'https://example.com/feed';
final url = Uri.parse(key);
final now = DateTime.utc(2026, 12, 10);

Stream<List<int>> body(int count, {required bool large}) async* {
  yield utf8.encode('<rss><channel><title>Show</title>');
  final notes = large ? 'x' * 22000 : '';
  for (var i = 0; i < count; i++) {
    final date = (8 + i ~/ 800).toString().padLeft(2, '0');
    yield utf8.encode(
      '<item><title>Episode $i</title><guid>g$i</guid>'
      '<pubDate>$date Dec 2026 00:00:00 +0000</pubDate>'
      '<enclosure url="https://example.com/$i.mp3" type="audio/mpeg"/>'
      '<description>$notes</description></item>',
    );
  }
  yield utf8.encode('</channel></rss>');
}

void main() {
  late AppDatabase db;
  late DriftPodcastRepository repo;
  late bool large;
  late int count;
  late int status;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    large = false;
    count = 1300;
    status = 200;
    repo = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient.streaming(
          (request, _) async => http.StreamedResponse(
            status == 200 ? body(count, large: large) : const Stream.empty(),
            status,
            request: request,
          ),
        ),
        userAgent: 'blackholecast-verifier',
      ),
      clock: () => now,
    );
  });
  tearDown(() => db.close());

  Future<List<Map<String, Object?>>> rows(String table) async =>
      (await db.customSelect('SELECT * FROM $table ORDER BY rowid').get())
          .map((r) => r.data)
          .toList();
  Future<Set<String>> guids() async =>
      (await rows('episodes')).map((r) => r['guid']! as String).toSet();

  test('uncapped oldest-first feed grows: protects needed episodes and user state', () async {
    expect((await repo.subscribe(url)).episodes, hasLength(1300));
    await db.customStatement("""
      INSERT INTO episode_states (feed_url, guid, position_ms, played, updated_at, device_id) VALUES
      ('$key','g797',321,0,'2026-12-10','d'), ('$key','g798',654,1,'2026-12-10','d');
    """);
    await db.customStatement(
      "INSERT INTO queue_items (feed_url,guid,position,added_at) VALUES ('$key','g796',0,'2026-12-10')",
    );
    await db.customStatement(
      "INSERT INTO downloads (feed_url,guid,local_path,state,created_at) VALUES ('$key','g795','one.mp3','completed','2026-12-10')",
    );
    await db.customStatement(
      "INSERT INTO bookmarks (id,feed_url,guid,position_ms,note,created_at,updated_at,device_id) VALUES ('b','$key','g798',654,'Keep this','2026-12-10','2026-12-10','d')",
    );
    await db.customStatement(
      "INSERT INTO listening_history (feed_url,guid,listened_at,episode_title,podcast_title,enclosure_url,updated_at,device_id) VALUES ('$key','g798','2026-12-10','Episode 798','Show','https://example.com/798.mp3','2026-12-10','d')",
    );
    const stateTables = [
      'episode_states',
      'queue_items',
      'downloads',
      'bookmarks',
      'listening_history',
    ];
    final before = {for (final t in stateTables) t: await rows(t)};
    large = true;
    count = 2100;
    await repo.refresh(url);
    final p = (await repo.watchSubscriptions().first).single;
    expect((p.totalEpisodes, p.episodeCap), (2100, 1000));
    // Top dated items: all 500 from Dec 10, then the first 500 from Dec 9.
    expect(await guids(), {
      'g795',
      'g796',
      'g797',
      for (var i = 800; i < 1300; i++) 'g$i',
      for (var i = 1600; i < 2100; i++) 'g$i',
    });
    for (final t in stateTables) {
      expect(await rows(t), before[t], reason: t);
    }
  });

  test(
    'failed load more leaves the whole podcast row and episodes unchanged',
    () async {
      large = true;
      await repo.subscribe(url);
      final podcasts = await rows('podcasts');
      final episodes = await rows('episodes');
      status = 503;
      await expectLater(
        repo.loadMoreEpisodes(url),
        throwsA(
          isA<FeedFetchException>().having((e) => e.statusCode, 'status', 503),
        ),
      );
      expect(await rows('podcasts'), podcasts);
      expect(await rows('episodes'), episodes);
    },
  );

  test(
    'loaded-back recently dated episodes are not auto-download candidates',
    () async {
      large = true;
      await repo.subscribe(url);
      Future<Set<String>> eligible() async =>
          (await db
                  .customSelect(
                    "SELECT guid FROM episodes WHERE first_seen_at >= '2026-12-08T00:00:00.000Z'",
                  )
                  .get())
              .map((r) => r.read<String>('guid'))
              .toSet();
      final before = await eligible();
      await repo.loadMoreEpisodes(url);
      expect(await eligible(), before);
    },
  );

  test(
    'loaded-back recently dated episodes remain out of New episodes',
    () async {
      large = true;
      await repo.subscribe(url);
      final old = (await repo.watchSubscriptions().first).single;
      final newGuids = newEpisodes(
        [old],
        {},
        now,
      ).map((item) => item.episode.guid).toSet();
      await repo.loadMoreEpisodes(url);
      final loaded = (await repo.watchSubscriptions().first).single;
      expect(loaded.totalEpisodes, isNull);
      expect((await rows('podcasts')).single['episode_cap'], 2000);
      expect(
        newEpisodes([loaded], {}, now).map((item) => item.episode.guid).toSet(),
        newGuids,
      );
    },
  );
}
