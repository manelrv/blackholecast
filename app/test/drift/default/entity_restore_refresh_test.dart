import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_bookmark_repository.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_history_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/database/drift_queue_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'generated/schema.dart';

/// I33, end to end with the real Drift repositories: a v21 database whose
/// podcast and episode titles hold raw `&#8211;` (stored before entity
/// decoding) is migrated to the current version and refreshed with the same feed body. The
/// titles come out decoded and no user row changes.
void main() {
  final verifier = SchemaVerifier(GeneratedHelper());
  const feedKey = 'https://a.example.com/feed';
  const t = '2026-01-03T00:00:00.000Z';
  const firstSeen = '2026-01-02T00:00:00.000Z';

  // CDATA: the way feeds carried the entities that the old parser kept raw.
  String item(String guid) =>
      '<item><title><![CDATA[Ep &#8211; $guid]]></title><guid>$guid</guid>'
      '<enclosure url="https://cdn.example.com/$guid.mp3" type="audio/mpeg"/>'
      '</item>';
  String body(List<String> guids) =>
      '<?xml version="1.0"?><rss version="2.0" '
      'xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>'
      '<title><![CDATA[Horizonte &#8211; Iker]]></title>'
      '<itunes:author><![CDATA[Iker &#8211; Co]]></itunes:author>'
      '${guids.map(item).join()}</channel></rss>';
  const allGuids = ['p', 's', 'a', 'd', 'q', 'h'];

  late Directory tmp;
  late File downloaded;
  late AppDatabase db;
  late List<http.Request> requests;
  late String served;
  late DriftPodcastRepository podcasts;
  late Map<String, List<Map<String, Object?>>> before;

  // Rewritten with the feed by design; everything else is user data.
  bool isFeedTable(String name) =>
      name == 'podcasts' ||
      name == 'episodes' ||
      name.startsWith('episode_search') ||
      name.startsWith('transcript_search') ||
      name == 'episode_soundbites' ||
      name.startsWith('podcast_p') && name != 'podcast_playback_settings' ||
      name == 'podcast_categories';

  Future<Map<String, List<Map<String, Object?>>>> userTables() async {
    final names = (await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .get());
    return {
      for (final n in names.map((r) => r.read<String>('name')))
        if (!isFeedTable(n))
          n: (await db.customSelect('SELECT * FROM $n ORDER BY 1, 2').get())
              .map((r) => r.data)
              .toList(),
    };
  }

  Future<Map<String, Map<String, Object?>>> episodes() async => {
    for (final r in await db.customSelect('SELECT * FROM episodes').get())
      r.read<String>('guid'): r.data,
  };

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('i33_');
    downloaded = File('${tmp.path}/d.mp3')..writeAsBytesSync([1, 2, 3]);
    final schema = await verifier.schemaAt(21);
    final stored = body(allGuids);
    final hash = sha256.convert(utf8.encode(stored)).toString();
    schema.rawDatabase.execute('''
      INSERT INTO podcasts (feed_url, title, author, type, added_at, updated_at,
        device_id, revision, uses_credentials, etag, last_modified, body_hash,
        last_refreshed_at)
      VALUES ('$feedKey','Horizonte &#8211; Iker','Iker &#8211; Co','episodic',
        '2026-01-01T00:00:00.000Z','$t','dev-1',3,0,'"e1"','Mon, 01 Jan 2026',
        '$hash','$t');
      INSERT INTO episodes (feed_url, guid, feed_index, title, enclosure_url,
        type, transcripts, first_seen_at)
      VALUES
        ${[for (final (i, g) in allGuids.indexed) "('$feedKey','$g',$i,'Ep &#8211; $g','https://cdn.example.com/$g.mp3','full','[]','$firstSeen')"].join(',')},
        ('$feedKey','gone-d',6,'Gone &#8211; d','https://cdn.example.com/gd.mp3','full','[]','$firstSeen'),
        ('$feedKey','gone-s',7,'Gone &#8211; s','https://cdn.example.com/gs.mp3','full','[]','$firstSeen'),
        ('$feedKey','gone-x',8,'Gone &#8211; x','https://cdn.example.com/gx.mp3','full','[]','$firstSeen');
      INSERT INTO episode_states (feed_url, guid, position_ms, played, played_at,
        updated_at, device_id) VALUES
        ('$feedKey','p',0,1,'$t','$t','dev-1'),
        ('$feedKey','s',5000,0,NULL,'$t','dev-1'),
        ('$feedKey','gone-s',7000,0,NULL,'$t','dev-1');
      INSERT INTO episode_archive (feed_url, guid, archived, updated_at, device_id)
      VALUES ('$feedKey','a',1,'$t','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, bytes, total, state,
        created_at, completed_at, auto) VALUES
        ('$feedKey','d','${downloaded.path}',3,3,'done','$t','$t',0),
        ('$feedKey','gone-d','${downloaded.path}',3,3,'done','$t','$t',0);
      INSERT INTO queue_items (feed_url, guid, position, added_at)
      VALUES ('$feedKey','q',0,'$t');
      INSERT INTO queue_meta (id, updated_at, device_id) VALUES (1,'$t','dev-1');
      INSERT INTO listening_history (feed_url, guid, listened_at, episode_title,
        podcast_title, enclosure_url, removed, updated_at, device_id)
      VALUES ('$feedKey','h','$t','Ep &#8211; h','Horizonte &#8211; Iker',
        'https://cdn.example.com/h.mp3',0,'$t','dev-1');
      INSERT INTO bookmarks (id, feed_url, guid, position_ms, note, created_at,
        removed, updated_at, device_id)
      VALUES ('b1','$feedKey','h',321,'Keep','$t',0,'$t','dev-1');
      INSERT INTO podcast_playback_settings (feed_url, speed, skip_intro_seconds,
        updated_at, device_id) VALUES ('$feedKey',1.5,10,'$t','dev-1');
      INSERT INTO podcast_episode_sorts (feed_url, sort, updated_at, device_id)
      VALUES ('$feedKey','oldest','$t','dev-1');
      INSERT INTO folders (id, name, colour, icon, position, removed, updated_at,
        device_id) VALUES ('f1','Folder',1,'book',0,0,'$t','dev-1');
      INSERT INTO podcast_folders (feed_url, folder_id, updated_at, device_id)
      VALUES ('$feedKey','f1','$t','dev-1');
      INSERT INTO smart_lists (id, name, colour, definition_json, removed,
        updated_at, device_id) VALUES ('sl','List',1,'{}',0,'$t','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, trim_saved_ms, updated_at)
      VALUES ('2026-01-03','$feedKey','dev-1',5000,1,2,3,'$t');
      INSERT INTO podcast_download_settings (feed_url, auto_download, keep_limit,
        enabled_at, generation) VALUES ('$feedKey',1,5,'2026-06-01T00:00:00.000Z',0);
      INSERT INTO auto_download_decisions (feed_url, guid, decided_at)
      VALUES ('$feedKey','a','$t');
      INSERT INTO sync_outbox (kind, item_key, enqueued_at)
      VALUES ('episode_state','$feedKey\ns','$t');
      INSERT INTO setting_stamps (key, updated_at, device_id)
      VALUES ('playback_speed','$t','dev-1');
      INSERT INTO settings (key, value) VALUES ('playback_speed','1.25');
      INSERT INTO transcript_indexed (feed_url, guid, source, line_count,
        file_stamp) VALUES ('$feedKey','p','opened',1,'');
      INSERT INTO transcript_lines (feed_url, guid, text)
      VALUES ('$feedKey','p','seedline');
      INSERT INTO generated_transcripts (id, feed_url, guid, language, model,
        size, sha256, created_at, removed, updated_at, device_id,
        origin_device_id, downloaded) VALUES
        ('g1','$feedKey','p','en','m',10,'abc','$t',0,'$t','dev-1','dev-1',1);
    ''');
    db = AppDatabase(schema.newConnection());
    // To the current version: the repositories read tables of the latest one
    // (the queue also reads `local_files`, v24).
    await verifier.migrateAndValidate(db, db.schemaVersion);
    before = await userTables();
    requests = [];
    served = stored;
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async {
          requests.add(request);
          final conditional =
              request.headers.containsKey('If-None-Match') ||
              request.headers.containsKey('If-Modified-Since');
          if (conditional) return http.Response('', 304);
          return http.Response(
            served,
            200,
            headers: {'content-type': 'application/rss+xml', 'etag': '"e2"'},
          );
        }),
        userAgent: 'test',
      ),
      clock: () => DateTime.utc(2026, 12, 14, 10),
    );
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('migrate and refresh with the same body: titles decoded, every user '
      'row unchanged, nothing new to notify, download or sync', () async {
    expect(before.keys, containsAll(['downloads', 'episode_states']));
    final episodesBefore = await episodes();
    expect(
      (await db
              .customSelect('SELECT etag, body_hash FROM podcasts')
              .getSingle())
          .data,
      {'etag': null, 'body_hash': null},
    );

    final summary = await podcasts.refreshAll();

    // The feed was downloaded in full, once, without conditional headers.
    expect(requests, hasLength(1));
    expect(
      requests.single.headers.keys.map((k) => k.toLowerCase()),
      isNot(anyOf(contains('if-none-match'), contains('if-modified-since'))),
    );
    expect(summary.failed, 0);
    expect(summary.attempted, 1);
    // No new-episode notification.
    expect(summary.newEpisodes, isEmpty);

    final podcast = await (db.select(db.podcasts)).getSingle();
    expect(podcast.title, 'Horizonte – Iker');
    expect(podcast.author, 'Iker – Co');
    expect(podcast.addedAt.toUtc(), DateTime.utc(2026, 1, 1));

    final after = await episodes();
    // `gone-x` is in no list, download, queue or started state: the feed
    // dropped it, as before this change.
    expect(after.keys.toSet(), {...episodesBefore.keys}..remove('gone-x'));
    for (final guid in allGuids) {
      expect(after[guid]!['title'], 'Ep – $guid');
    }
    // firstSeenAt kept: no episode is newer than the auto-download start, and
    // the sync-visible columns are those of before.
    for (final guid in after.keys) {
      expect(
        after[guid]!['first_seen_at'],
        episodesBefore[guid]!['first_seen_at'],
        reason: guid,
      );
    }
    expect(
      await db
          .customSelect(
            'SELECT guid FROM episodes e JOIN podcast_download_settings s '
            'ON s.feed_url = e.feed_url WHERE e.first_seen_at >= s.enabled_at',
          )
          .get(),
      isEmpty,
      reason: 'no auto-download candidate',
    );

    // Every user table, row by row (public data, nothing but the feed's own
    // tables may differ).
    expect(await userTables(), before);
    expect(downloaded.existsSync(), isTrue);
    expect(downloaded.readAsBytesSync(), [1, 2, 3]);

    // Through the public repositories.
    final states = DriftEpisodeStateRepository(db);
    expect((await states.watchAll().first).length, greaterThanOrEqualTo(2));
    final history = (await DriftHistoryRepository(db).watch().first).single;
    expect(history.episodeTitle, 'Ep – h');
    expect(history.podcastTitle, 'Horizonte – Iker');
    expect(
      (await DriftQueueRepository(db).watch().first).map((q) => q.episode.guid),
      ['q'],
    );
    expect(
      (await DriftBookmarkRepository(db).watchAll().first).single.note,
      'Keep',
    );
  });

  test('a second refresh now answers 304 and stores nothing again', () async {
    await podcasts.refreshAll();
    requests.clear();
    final summary = await podcasts.refreshAll();
    expect(
      requests.single.headers.keys.map((k) => k.toLowerCase()),
      contains(anyOf('if-none-match', 'if-modified-since')),
    );
    expect(summary.newEpisodes, isEmpty);
    expect(await userTables(), before);
  });

  test('a feed that no longer lists a downloaded or a started episode keeps '
      'it, with its stored title', () async {
    served = body(['p', 'a']);
    final summary = await podcasts.refreshAll();
    expect(summary.newEpisodes, isEmpty);
    final after = await episodes();
    // Listed: p, a. Kept: downloaded (d, gone-d), started (s, gone-s), queued (q).
    expect(after.keys.toSet(), {'p', 'a', 'd', 's', 'q', 'gone-d', 'gone-s'});
    expect(after.containsKey('gone-x'), isFalse, reason: 'nothing needs it');
    expect(after['gone-d']!['title'], 'Gone &#8211; d');
    expect(after['gone-d']!['first_seen_at'], firstSeen);
    expect(await userTables(), before);
    expect(downloaded.existsSync(), isTrue);
  });

  test('unchanged refresh retains an opened transcript after audio '
      'deletion', () async {
    await db.customStatement(
      "INSERT INTO transcript_indexed (feed_url, guid, source, line_count, "
      "file_stamp) VALUES (?, 'gone-x', 'opened', 1, '')",
      [feedKey],
    );
    await db.customStatement(
      "INSERT INTO transcript_lines (feed_url, guid, text) "
      "VALUES (?, 'gone-x', 'distinctneedle')",
      [feedKey],
    );
    final original = await userTables();
    expect((await podcasts.refreshAll()).newEpisodes, isEmpty);
    expect(await userTables(), original);
    expect(
      await db
          .customSelect(
            "SELECT rowid FROM transcript_search "
            "WHERE transcript_search MATCH 'distinctneedle'",
          )
          .get(),
      hasLength(1),
    );
  });

  test('refused, removed and other-feed transcripts do not retain an '
      'episode', () async {
    await db.customStatement(
      "INSERT INTO transcript_indexed (feed_url, guid, source, line_count, "
      "file_stamp) VALUES (?, 'gone-x', 'refused', 0, '')",
      [feedKey],
    );
    await db.customStatement(
      "INSERT INTO generated_transcripts (id, feed_url, guid, size, sha256, "
      "created_at, removed, updated_at, device_id) VALUES "
      "('dead', ?, 'gone-x', 1, 'x', '$t', 1, '$t', 'dev-1'), "
      "('other', 'https://other.example.com/feed', 'gone-x', 1, 'x', '$t', 0, "
      "'$t', 'dev-1')",
      [feedKey],
    );
    final ledger = (await userTables())['generated_transcripts'];
    expect((await podcasts.refreshAll()).failed, 0);
    expect((await episodes()).containsKey('gone-x'), isFalse);
    expect((await userTables())['generated_transcripts'], ledger);
  });

  test('a changed feed keeps an episode that owns transcript data, '
      'opened or generated', () async {
    await db.customStatement(
      "INSERT INTO transcript_indexed (feed_url, guid, source, line_count, "
      "file_stamp) VALUES (?, 'gone-x', 'opened', 1, '')",
      [feedKey],
    );
    await db.customStatement(
      "INSERT INTO transcript_lines (feed_url, guid, text) "
      "VALUES (?, 'gone-x', 'distinctneedle')",
      [feedKey],
    );
    // Generated text whose index rows are absent: the row alone owns it.
    await db.customStatement(
      "INSERT INTO episodes (feed_url, guid, feed_index, title, "
      "enclosure_url, type, transcripts, first_seen_at) VALUES "
      "(?, 'gone-g', 9, 'Gone g', 'https://cdn.example.com/gg.mp3', 'full', "
      "'[]', '$firstSeen')",
      [feedKey],
    );
    await db.customStatement(
      "INSERT INTO generated_transcripts (id, feed_url, guid, size, sha256, "
      "created_at, removed, updated_at, device_id) "
      "VALUES ('g2', ?, 'gone-g', 1, 'x', '$t', 0, '$t', 'dev-1')",
      [feedKey],
    );
    final original = await userTables();
    served = body(['p', 'a']);
    expect((await podcasts.refreshAll()).newEpisodes, isEmpty);
    expect((await episodes()).keys, containsAll(['gone-x', 'gone-g']));
    expect(await userTables(), original);
    expect(
      await db
          .customSelect(
            "SELECT rowid FROM transcript_search "
            "WHERE transcript_search MATCH 'distinctneedle'",
          )
          .get(),
      hasLength(1),
    );
  });

  test('re-store does not decode an already-parsed kept title again', () async {
    const title = 'HTML lesson: type &amp;';
    await db.customStatement(
      "UPDATE episodes SET title = ? WHERE guid = 'gone-d'",
      [title],
    );
    await podcasts.refreshAll();
    expect((await episodes())['gone-d']!['title'], title);
  });
}
