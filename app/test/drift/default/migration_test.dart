import 'dart:convert';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';

import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;
import 'generated/schema_v3.dart' as v3;

/// Migration tests with drift's generated schema helpers. The schemas come
/// from `drift_schemas/` (`dart run drift_dev make-migrations`).
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('every released schema migrates to the next ones', () {
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      for (final toVersion in versions.skip(i + 1)) {
        test('v$fromVersion to v$toVersion', () async {
          final schema = await verifier.schemaAt(fromVersion);
          final db = AppDatabase(schema.newConnection());
          await verifier.migrateAndValidate(db, toVersion);
          await db.close();
        });
      }
    }
  });

  test('a fresh install creates exactly the v17 schema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 17);
  });

  test('a fresh install has an empty downloads table', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.select(db.downloads).get(), isEmpty);
  });

  test('a fresh install has an empty queue and a working database', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.select(db.queueItems).get(), isEmpty);
    expect(await db.select(db.queueMeta).get(), isEmpty);
    expect(await db.deviceId(), matches(RegExp(r'^[0-9a-f]{32}$')));
  });

  test(
    'v1 to v2 keeps every row and value and starts an empty queue',
    () async {
      // Rows as they sit in a v1 database: dates are UTC ISO-8601 text.
      const podcasts = [
        (
          'https://a.example.com/feed',
          'Alpha',
          'Ann',
          'About alpha',
          'https://a.example.com',
          'https://a.example.com/c.png',
          'en',
          'serial',
          '2026-01-02T03:04:05.000Z',
          0,
          '2026-02-03T04:05:06.000Z',
          'dev-1',
        ),
        (
          'https://b.example.com/feed?token=x',
          'Bravo',
          null,
          null,
          null,
          null,
          null,
          'episodic',
          '2026-01-05T00:00:00.000Z',
          1,
          '2026-03-01T12:00:00.000Z',
          'dev-2',
        ),
      ];
      const episodes = [
        (
          'https://a.example.com/feed',
          'g1',
          0,
          'Episode one',
          'Desc',
          'https://a.example.com/1',
          'https://a.example.com/1.png',
          'https://cdn.example.com/1.mp3',
          1234,
          'audio/mpeg',
          '2026-01-01T10:00:00.000Z',
          3600000,
          2,
          'Volume two',
          1.5,
          'Ep 1.5',
          'bonus',
          1,
          '[{"url":"https://t.example.com/1.vtt","mimeType":"text/vtt"}]',
          'https://a.example.com/1.json',
          'application/json+chapters',
        ),
        (
          'https://a.example.com/feed',
          'g2',
          1,
          'Episode two',
          null,
          null,
          null,
          'https://cdn.example.com/2.mp3',
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          'full',
          null,
          '[]',
          null,
          null,
        ),
        (
          'https://b.example.com/feed?token=x',
          'h1',
          0,
          'Bravo episode',
          null,
          null,
          null,
          'https://cdn.example.com/b.mp3',
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          'trailer',
          0,
          '[]',
          null,
          null,
        ),
      ];
      const states = [
        (
          'https://a.example.com/feed',
          'g1',
          90000,
          0,
          null,
          '2026-02-03T04:05:06.000Z',
          'dev-1',
        ),
        (
          'https://a.example.com/feed',
          'g2',
          0,
          1,
          '2026-02-04T05:06:07.000Z',
          '2026-02-04T05:06:07.000Z',
          'dev-2',
        ),
      ];
      const settings = [
        ('device_id', '0123456789abcdef0123456789abcdef'),
        ('playback_speed', '1.5'),
        ('skip_back_seconds', '30'),
      ];

      await verifier.testWithDataIntegrity(
        oldVersion: 1,
        newVersion: 2,
        createOld: v1.DatabaseAtV1.new,
        createNew: v2.DatabaseAtV2.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insertAll(oldDb.podcasts, [
            for (final r in podcasts)
              v1.PodcastsData(
                feedUrl: r.$1,
                title: r.$2,
                author: r.$3,
                description: r.$4,
                link: r.$5,
                imageUrl: r.$6,
                language: r.$7,
                type: r.$8,
                addedAt: r.$9,
                removed: r.$10,
                updatedAt: r.$11,
                deviceId: r.$12,
              ),
          ]);
          batch.insertAll(oldDb.episodes, [
            for (final r in episodes)
              v1.EpisodesData(
                feedUrl: r.$1,
                guid: r.$2,
                feedIndex: r.$3,
                title: r.$4,
                description: r.$5,
                link: r.$6,
                imageUrl: r.$7,
                enclosureUrl: r.$8,
                enclosureLengthBytes: r.$9,
                enclosureMimeType: r.$10,
                publishedAt: r.$11,
                durationMs: r.$12,
                season: r.$13,
                seasonName: r.$14,
                number: r.$15,
                numberDisplay: r.$16,
                type: r.$17,
                explicit: r.$18,
                transcripts: r.$19,
                chaptersUrl: r.$20,
                chaptersMimeType: r.$21,
              ),
          ]);
          batch.insertAll(oldDb.episodeStates, [
            for (final r in states)
              v1.EpisodeStatesData(
                feedUrl: r.$1,
                guid: r.$2,
                positionMs: r.$3,
                played: r.$4,
                playedAt: r.$5,
                updatedAt: r.$6,
                deviceId: r.$7,
              ),
          ]);
          batch.insertAll(oldDb.settings, [
            for (final r in settings) v1.SettingsData(key: r.$1, value: r.$2),
          ]);
        },
        validateItems: (newDb) async {
          final podcastRows = await (newDb.select(
            newDb.podcasts,
          )..orderBy([(t) => OrderingTerm.asc(t.feedUrl)])).get();
          expect(podcastRows, [
            for (final r in podcasts)
              v2.PodcastsData(
                feedUrl: r.$1,
                title: r.$2,
                author: r.$3,
                description: r.$4,
                link: r.$5,
                imageUrl: r.$6,
                language: r.$7,
                type: r.$8,
                addedAt: r.$9,
                removed: r.$10,
                updatedAt: r.$11,
                deviceId: r.$12,
              ),
          ]);
          final episodeRows =
              await (newDb.select(newDb.episodes)..orderBy([
                    (t) => OrderingTerm.asc(t.feedUrl),
                    (t) => OrderingTerm.asc(t.guid),
                  ]))
                  .get();
          expect(episodeRows, [
            for (final r in episodes)
              v2.EpisodesData(
                feedUrl: r.$1,
                guid: r.$2,
                feedIndex: r.$3,
                title: r.$4,
                description: r.$5,
                link: r.$6,
                imageUrl: r.$7,
                enclosureUrl: r.$8,
                enclosureLengthBytes: r.$9,
                enclosureMimeType: r.$10,
                publishedAt: r.$11,
                durationMs: r.$12,
                season: r.$13,
                seasonName: r.$14,
                number: r.$15,
                numberDisplay: r.$16,
                type: r.$17,
                explicit: r.$18,
                transcripts: r.$19,
                chaptersUrl: r.$20,
                chaptersMimeType: r.$21,
              ),
          ]);
          final stateRows = await (newDb.select(
            newDb.episodeStates,
          )..orderBy([(t) => OrderingTerm.asc(t.guid)])).get();
          expect(stateRows, [
            for (final r in states)
              v2.EpisodeStatesData(
                feedUrl: r.$1,
                guid: r.$2,
                positionMs: r.$3,
                played: r.$4,
                playedAt: r.$5,
                updatedAt: r.$6,
                deviceId: r.$7,
              ),
          ]);
          final settingRows = await (newDb.select(
            newDb.settings,
          )..orderBy([(t) => OrderingTerm.asc(t.key)])).get();
          expect(settingRows, [
            for (final r
                in settings.toList()..sort((a, b) => a.$1.compareTo(b.$1)))
              v2.SettingsData(key: r.$1, value: r.$2),
          ]);
          expect(await newDb.select(newDb.queueItems).get(), isEmpty);
          expect(await newDb.select(newDb.queueMeta).get(), isEmpty);
        },
      );
    },
  );

  test(
    'a migrated database keeps its device id and accepts queue rows',
    () async {
      final schema = await verifier.schemaAt(1);
      schema.rawDatabase.execute(
        "INSERT INTO settings (\"key\", value) VALUES ('device_id', 'abc')",
      );
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      expect(await db.deviceId(), 'abc');
      await db
          .into(db.queueItems)
          .insert(
            QueueItemsCompanion.insert(
              feedUrl: 'https://a.example.com/feed',
              guid: 'g1',
              position: 0,
              addedAt: DateTime.utc(2026, 1, 1),
            ),
          );
      expect(await db.select(db.queueItems).get(), hasLength(1));
    },
  );

  test(
    'v2 to v3 keeps every v2 row and value and starts empty downloads',
    () async {
      const feedA = 'https://a.example.com/feed';
      const feedB = 'https://b.example.com/feed?token=x';
      await verifier.testWithDataIntegrity(
        oldVersion: 2,
        newVersion: 3,
        createOld: v2.DatabaseAtV2.new,
        createNew: v3.DatabaseAtV3.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insert(
            oldDb.podcasts,
            v2.PodcastsData(
              feedUrl: feedA,
              title: 'Alpha',
              author: 'Ann',
              description: 'About alpha',
              link: 'https://a.example.com',
              imageUrl: 'https://a.example.com/c.png',
              language: 'en',
              type: 'serial',
              addedAt: '2026-01-02T03:04:05.000Z',
              removed: 0,
              updatedAt: '2026-02-03T04:05:06.000Z',
              deviceId: 'dev-1',
            ),
          );
          batch.insert(
            oldDb.podcasts,
            v2.PodcastsData(
              feedUrl: feedB,
              title: 'Bravo',
              type: 'episodic',
              addedAt: '2026-01-05T00:00:00.000Z',
              removed: 1,
              updatedAt: '2026-03-01T12:00:00.000Z',
              deviceId: 'dev-2',
            ),
          );
          batch.insert(
            oldDb.episodes,
            v2.EpisodesData(
              feedUrl: feedA,
              guid: 'g1',
              feedIndex: 0,
              title: 'Episode one',
              description: 'Desc',
              link: 'https://a.example.com/1',
              imageUrl: 'https://a.example.com/1.png',
              enclosureUrl: 'https://cdn.example.com/1.mp3',
              enclosureLengthBytes: 1234,
              enclosureMimeType: 'audio/mpeg',
              publishedAt: '2026-01-01T10:00:00.000Z',
              durationMs: 3600000,
              season: 2,
              seasonName: 'Volume two',
              number: 1.5,
              numberDisplay: 'Ep 1.5',
              type: 'bonus',
              explicit: 1,
              transcripts: '[{"url":"https://t.example.com/1.vtt"}]',
              chaptersUrl: 'https://a.example.com/1.json',
              chaptersMimeType: 'application/json+chapters',
            ),
          );
          batch.insert(
            oldDb.episodes,
            v2.EpisodesData(
              feedUrl: feedA,
              guid: 'g2',
              feedIndex: 1,
              title: 'Episode two',
              enclosureUrl: 'https://cdn.example.com/2.mp3',
              type: 'full',
              transcripts: '[]',
            ),
          );
          batch.insert(
            oldDb.episodeStates,
            v2.EpisodeStatesData(
              feedUrl: feedA,
              guid: 'g1',
              positionMs: 90000,
              played: 0,
              updatedAt: '2026-02-03T04:05:06.000Z',
              deviceId: 'dev-1',
            ),
          );
          batch.insert(
            oldDb.episodeStates,
            v2.EpisodeStatesData(
              feedUrl: feedA,
              guid: 'g2',
              positionMs: 0,
              played: 1,
              playedAt: '2026-02-04T05:06:07.000Z',
              updatedAt: '2026-02-04T05:06:07.000Z',
              deviceId: 'dev-2',
            ),
          );
          batch.insert(
            oldDb.settings,
            v2.SettingsData(
              key: 'device_id',
              value: '0123456789abcdef0123456789abcdef',
            ),
          );
          batch.insert(
            oldDb.settings,
            v2.SettingsData(key: 'autoplay_queue', value: 'false'),
          );
          batch.insert(
            oldDb.queueItems,
            v2.QueueItemsData(
              feedUrl: feedA,
              guid: 'g2',
              position: 0,
              addedAt: '2026-02-05T00:00:00.000Z',
            ),
          );
          batch.insert(
            oldDb.queueItems,
            v2.QueueItemsData(
              feedUrl: feedA,
              guid: 'g1',
              position: 1,
              addedAt: '2026-02-06T00:00:00.000Z',
            ),
          );
          batch.insert(
            oldDb.queueMeta,
            v2.QueueMetaData(
              id: 1,
              updatedAt: '2026-02-06T00:00:00.000Z',
              deviceId: 'dev-1',
            ),
          );
        },
        validateItems: (newDb) async {
          final podcasts = await (newDb.select(
            newDb.podcasts,
          )..orderBy([(t) => OrderingTerm.asc(t.feedUrl)])).get();
          expect(
            podcasts.map((p) => (p.feedUrl, p.title, p.author, p.removed)),
            [(feedA, 'Alpha', 'Ann', 0), (feedB, 'Bravo', null, 1)],
          );
          expect(podcasts.first.description, 'About alpha');
          expect(podcasts.first.addedAt, '2026-01-02T03:04:05.000Z');
          expect(podcasts.first.type, 'serial');
          expect(podcasts.first.deviceId, 'dev-1');
          final episodes =
              await (newDb.select(newDb.episodes)..orderBy([
                    (t) => OrderingTerm.asc(t.feedUrl),
                    (t) => OrderingTerm.asc(t.guid),
                  ]))
                  .get();
          expect(episodes.map((e) => (e.guid, e.title, e.feedIndex)), [
            ('g1', 'Episode one', 0),
            ('g2', 'Episode two', 1),
          ]);
          final g1 = episodes.first;
          expect(g1.enclosureUrl, 'https://cdn.example.com/1.mp3');
          expect(g1.enclosureLengthBytes, 1234);
          expect(g1.durationMs, 3600000);
          expect(g1.number, 1.5);
          expect(g1.explicit, 1);
          expect(g1.transcripts, '[{"url":"https://t.example.com/1.vtt"}]');
          expect(g1.chaptersMimeType, 'application/json+chapters');
          final states = await (newDb.select(
            newDb.episodeStates,
          )..orderBy([(t) => OrderingTerm.asc(t.guid)])).get();
          expect(states.map((s) => (s.guid, s.positionMs, s.played)), [
            ('g1', 90000, 0),
            ('g2', 0, 1),
          ]);
          expect(states.last.playedAt, '2026-02-04T05:06:07.000Z');
          final settings = await (newDb.select(
            newDb.settings,
          )..orderBy([(t) => OrderingTerm.asc(t.key)])).get();
          expect(settings.map((s) => (s.key, s.value)), [
            ('autoplay_queue', 'false'),
            ('device_id', '0123456789abcdef0123456789abcdef'),
          ]);
          final queue = await (newDb.select(
            newDb.queueItems,
          )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();
          expect(queue.map((q) => (q.guid, q.position)), [
            ('g2', 0),
            ('g1', 1),
          ]);
          final meta = await newDb.select(newDb.queueMeta).get();
          expect(meta.single.deviceId, 'dev-1');
          expect(meta.single.updatedAt, '2026-02-06T00:00:00.000Z');
          expect(await newDb.select(newDb.downloads).get(), isEmpty);
        },
      );
    },
  );

  test('a v3 database accepts and returns a download row', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.downloads)
        .insert(
          DownloadsCompanion.insert(
            feedUrl: 'https://a.example.com/feed',
            guid: 'g1',
            localPath: 'abc.mp3',
            state: 'queued',
            createdAt: DateTime.utc(2026, 5, 1),
          ),
        );
    final row = (await db.select(db.downloads).get()).single;
    expect(row.bytes, 0);
    expect(row.total, isNull);
    expect(row.error, isNull);
    expect(row.completedAt, isNull);
    expect(row.createdAt, DateTime.utc(2026, 5, 1));
  });

  test(
    'v2 to v3 leaves every row of every v2 table identical, column for column',
    () async {
      const tables = [
        'podcasts',
        'episodes',
        'episode_states',
        'settings',
        'queue_items',
        'queue_meta',
      ];
      final schema = await verifier.schemaAt(2);
      final raw = schema.rawDatabase;
      // Rows with every column set, and rows with every nullable one unset.
      raw.execute('''
      INSERT INTO podcasts VALUES
        ('https://a.example.com/feed','Alpha','Ann','About','https://a.example.com',
         'https://a.example.com/c.png','en','serial','2026-01-02T03:04:05.000Z',0,
         '2026-02-03T04:05:06.000Z','dev-1'),
        ('https://b.example.com/feed','Bravo',NULL,NULL,NULL,NULL,NULL,'episodic',
         '2026-01-05T00:00:00.000Z',1,'2026-03-01T12:00:00.000Z','dev-2');
      INSERT INTO episodes VALUES
        ('https://a.example.com/feed','g1',0,'Episode one','Desc','https://a.example.com/1',
         'https://a.example.com/1.png','https://cdn.example.com/1.mp3',1234,'audio/mpeg',
         '2026-01-01T10:00:00.000Z',3600000,2,'Volume two',1.5,'Ep 1.5','bonus',1,
         '[{"url":"https://t.example.com/1.vtt"}]','https://a.example.com/1.json',
         'application/json+chapters'),
        ('https://a.example.com/feed','g2',1,'Episode two',NULL,NULL,NULL,
         'https://cdn.example.com/2.mp3',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'full',
         NULL,'[]',NULL,NULL);
      INSERT INTO episode_states VALUES
        ('https://a.example.com/feed','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1'),
        ('https://a.example.com/feed','g2',0,1,'2026-02-04T05:06:07.000Z',
         '2026-02-04T05:06:07.000Z','dev-2');
      INSERT INTO settings VALUES
        ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5'),
        ('autoplay_queue','false');
      INSERT INTO queue_items VALUES
        ('https://a.example.com/feed','g2',0,'2026-02-05T00:00:00.000Z'),
        ('https://a.example.com/feed','g1',1,'2026-02-06T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
    ''');

      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      List<Map<String, Object?>> rawColumns(String table) => [
        for (final r in raw.select('PRAGMA table_info($table)'))
          Map<String, Object?>.of(r),
      ];
      final rowsBefore = {for (final t in tables) t: rawRows(t)};
      final columnsBefore = {for (final t in tables) t: rawColumns(t)};
      for (final t in tables) {
        expect(rowsBefore[t], isNotEmpty, reason: '$t has test data');
      }

      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      // Opening runs the migration.
      expect(await db.select(db.downloads).get(), isEmpty);

      for (final t in tables) {
        // The v3 to v4 step appends columns: compare the v2 columns only.
        final names = [for (final c in columnsBefore[t]!) c['name']! as String];
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${names.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, rowsBefore[t], reason: 'every column of every $t row');
        final columnsAfter = [
          for (final r in await db.customSelect('PRAGMA table_info($t)').get())
            Map<String, Object?>.of(r.data),
        ];
        expect(
          columnsAfter.take(names.length).toList(),
          columnsBefore[t],
          reason: 'the columns of $t are unchanged',
        );
      }
    },
  );

  test('v2 to v3 creates the downloads table with its columns', () async {
    final schema = await verifier.schemaAt(2);
    final db = AppDatabase(schema.newConnection());
    addTearDown(db.close);
    final columns = [
      for (final r
          in await db.customSelect('PRAGMA table_info(downloads)').get())
        (r.data['name'], r.data['type'], r.data['notnull']),
    ];
    expect(columns.map((c) => c.$1), [
      'feed_url',
      'guid',
      'local_path',
      'bytes',
      'total',
      'state',
      'error',
      'created_at',
      'completed_at',
      // The v4 to v5 step appends the auto flag.
      'auto',
    ]);
    expect(columns[8], ('completed_at', 'TEXT', 0));
    expect(columns.last, ('auto', 'INTEGER', 1));
  });

  group('v3 to v4 (feed refresh state)', () {
    const feedA = 'https://a.example.com/feed';
    const feedB = 'https://b.example.com/feed?token=x';

    test('keeps every column of every row of every v3 table; the six new '
        'columns are null', () async {
      const tables = [
        'podcasts',
        'episodes',
        'episode_states',
        'settings',
        'queue_items',
        'queue_meta',
        'downloads',
      ];
      final schema = await verifier.schemaAt(3);
      final raw = schema.rawDatabase;
      // Rows with every column set, and rows with every nullable one unset.
      raw.execute('''
      INSERT INTO podcasts VALUES
        ('$feedA','Alpha','Ann','About','https://a.example.com',
         'https://a.example.com/c.png','en','serial','2026-01-02T03:04:05.000Z',0,
         '2026-02-03T04:05:06.000Z','dev-1'),
        ('$feedB','Bravo',NULL,NULL,NULL,NULL,NULL,'episodic',
         '2026-01-05T00:00:00.000Z',1,'2026-03-01T12:00:00.000Z','dev-2');
      INSERT INTO episodes VALUES
        ('$feedA','g1',0,'Episode one','Desc','https://a.example.com/1',
         'https://a.example.com/1.png','https://cdn.example.com/1.mp3',1234,'audio/mpeg',
         '2026-01-01T10:00:00.000Z',3600000,2,'Volume two',1.5,'Ep 1.5','bonus',1,
         '[{"url":"https://t.example.com/1.vtt"}]','https://a.example.com/1.json',
         'application/json+chapters'),
        ('$feedA','g2',1,'Episode two',NULL,NULL,NULL,
         'https://cdn.example.com/2.mp3',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,'full',
         NULL,'[]',NULL,NULL);
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1'),
        ('$feedA','g2',0,1,'2026-02-04T05:06:07.000Z',
         '2026-02-04T05:06:07.000Z','dev-2');
      INSERT INTO settings VALUES
        ('device_id','0123456789abcdef0123456789abcdef'),
        ('allow_mobile_data','true');
      INSERT INTO queue_items VALUES
        ('$feedA','g2',0,'2026-02-05T00:00:00.000Z'),
        ('$feedA','g1',1,'2026-02-06T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads VALUES
        ('$feedA','g1','abc.mp3',1234,1234,'downloaded',NULL,
         '2026-02-01T00:00:00.000Z','2026-02-02T00:00:00.000Z'),
        ('$feedA','g2','def.mp3',0,NULL,'failed','incomplete',
         '2026-02-03T00:00:00.000Z',NULL);
    ''');

      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
      }

      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      // Opening runs the migration.
      expect(await db.select(db.downloads).get(), hasLength(2));

      for (final t in tables) {
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(
          after,
          before[t],
          reason: 'every original column of every $t row',
        );
      }

      for (final r
          in await db
              .customSelect('SELECT uses_credentials FROM podcasts')
              .get()) {
        expect(r.data['uses_credentials'], 0, reason: 'false for v3 rows');
      }
      for (final r
          in await db.customSelect('SELECT revision FROM podcasts').get()) {
        expect(r.data['revision'], 0, reason: 'revision starts at 0');
      }
      for (final (table, names) in [
        (
          'podcasts',
          [
            'etag',
            'last_modified',
            'body_hash',
            'last_refreshed_at',
            'refresh_error',
          ],
        ),
        ('episodes', ['first_seen_at']),
      ]) {
        final rows = await db.customSelect('SELECT * FROM $table').get();
        expect(rows, isNotEmpty);
        for (final r in rows) {
          for (final n in names) {
            expect(r.data.containsKey(n), isTrue, reason: '$table.$n exists');
            expect(r.data[n], isNull, reason: '$table.$n starts null');
          }
        }
      }
    });

    test('a migrated database reads and writes the new columns', () async {
      final schema = await verifier.schemaAt(3);
      schema.rawDatabase.execute(
        "INSERT INTO podcasts VALUES ('$feedA','Alpha',NULL,NULL,NULL,NULL,"
        "NULL,'episodic','2026-01-02T03:04:05.000Z',0,"
        "'2026-02-03T04:05:06.000Z','dev-1')",
      );
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      final before = await db.select(db.podcasts).getSingle();
      expect(before.etag, isNull);
      expect(before.refreshError, isNull);
      await (db.update(db.podcasts)).write(
        PodcastsCompanion(
          etag: const Value('"e"'),
          lastRefreshedAt: Value(DateTime.utc(2026, 5, 1)),
          refreshError: const Value('network'),
        ),
      );
      final after = await db.select(db.podcasts).getSingle();
      expect(after.etag, '"e"');
      expect(after.lastRefreshedAt, DateTime.utc(2026, 5, 1));
      expect(after.refreshError, 'network');
    });
  });

  group('v4 to v5 (auto-downloads)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV4() async {
      final schema = await verifier.schemaAt(4);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, etag, last_modified, body_hash, last_refreshed_at,
        refresh_error, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1','"e"','Mon','abc',
        '2026-04-01T00:00:00.000Z','network',7,1);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type, first_seen_at)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full',
        '2026-04-01T00:00:00.000Z');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads VALUES
        ('$feedA','g1','abc.mp3',1234,1234,'downloaded',NULL,
         '2026-02-01T00:00:00.000Z','2026-02-02T00:00:00.000Z'),
        ('$feedA','g2','def.mp3',0,NULL,'failed','incomplete',
         '2026-02-03T00:00:00.000Z',NULL);
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v4 table', () async {
      final (:db, :before, :columns) = await openV4();
      expect(await db.select(db.downloads).get(), hasLength(2));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        // v15 clears the feed cache validators (see sponsor_migration_test).
        final expected = [
          for (final row in before[t]!)
            {
              for (final e in row.entries)
                e.key:
                    t == 'podcasts' &&
                        const {
                          'etag',
                          'last_modified',
                          'body_hash',
                        }.contains(e.key)
                    ? null
                    : e.value,
            },
        ];
        expect(after, expected, reason: 'every original column of $t');
      }
    });

    test(
      'existing downloads are manual and the new tables are empty',
      () async {
        final (:db, before: _, columns: _) = await openV4();
        final downloads = await db.select(db.downloads).get();
        expect(downloads, hasLength(2));
        expect(downloads.map((d) => d.auto), everyElement(isFalse));
        expect(await db.select(db.podcastDownloadSettings).get(), isEmpty);
        expect(await db.select(db.autoDownloadDecisions).get(), isEmpty);
      },
    );

    test('a migrated database reads and writes the new columns', () async {
      final (:db, before: _, columns: _) = await openV4();
      await db
          .into(db.podcastDownloadSettings)
          .insert(PodcastDownloadSettingsCompanion.insert(feedUrl: feedA));
      final defaults = await db.select(db.podcastDownloadSettings).getSingle();
      expect(defaults.autoDownload, isFalse);
      expect(defaults.keepLimit, 3);
      expect(defaults.enabledAt, isNull);
      expect(defaults.generation, 0);
      await (db.update(db.downloads)..where((d) => d.guid.equals('g2'))).write(
        const DownloadsCompanion(auto: Value(true)),
      );
      final g2 = await (db.select(
        db.downloads,
      )..where((d) => d.guid.equals('g2'))).getSingle();
      expect(g2.auto, isTrue);
    });

    test('migrates and validates against the exact v9 schema', () async {
      final (:db, before: _, columns: _) = await openV4();
      await verifier.migrateAndValidate(db, 9);
    });
  });

  group('v5 to v6 (sync)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV5() async {
      final schema = await verifier.schemaAt(5);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v5 table', () async {
      final (:db, :before, :columns) = await openV5();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new tables start empty and work', () async {
      final (:db, before: _, columns: _) = await openV5();
      expect(await db.select(db.syncOutbox).get(), isEmpty);
      expect(await db.select(db.settingStamps).get(), isEmpty);
      expect(await db.select(db.syncQueueRetained).get(), isEmpty);
      await db.enqueueSync('queue', '');
      final row = await db.select(db.syncOutbox).getSingle();
      expect((row.kind, row.itemKey), ('queue', ''));
      expect(await db.clockOffsetMs(), 0);
    });

    test('migrates and validates against the exact v9 schema', () async {
      final (:db, before: _, columns: _) = await openV5();
      await verifier.migrateAndValidate(db, 9);
    });
  });

  group('v6 to v7 (per-podcast playback settings)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
      'sync_outbox',
      'setting_stamps',
      'sync_queue_retained',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV6() async {
      final schema = await verifier.schemaAt(6);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v6 table', () async {
      final (:db, :before, :columns) = await openV6();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new table starts empty and works', () async {
      final (:db, before: _, columns: _) = await openV6();
      expect(await db.select(db.podcastPlaybackSettings).get(), isEmpty);
      await db
          .into(db.podcastPlaybackSettings)
          .insert(
            PodcastPlaybackSettingsCompanion.insert(
              feedUrl: feedA,
              updatedAt: DateTime.utc(2026, 3),
              deviceId: 'dev-1',
            ),
          );
      final row = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(row.speed, isNull);
      expect(row.skipIntroSeconds, 0);
      expect(row.skipOutroSeconds, 0);
    });

    test('migrates and validates against the exact v9 schema', () async {
      final (:db, before: _, columns: _) = await openV6();
      await verifier.migrateAndValidate(db, 9);
    });
  });

  group('v7 to v8 (listening history)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
      'sync_outbox',
      'setting_stamps',
      'sync_queue_retained',
      'podcast_playback_settings',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV7() async {
      final schema = await verifier.schemaAt(7);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
      INSERT INTO podcast_playback_settings VALUES ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v7 table', () async {
      final (:db, :before, :columns) = await openV7();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new table starts empty and works, with its defaults', () async {
      final (:db, before: _, columns: _) = await openV7();
      expect(await db.select(db.listeningHistory).get(), isEmpty);
      await db
          .into(db.listeningHistory)
          .insert(
            ListeningHistoryCompanion.insert(
              feedUrl: feedA,
              guid: 'g1',
              listenedAt: DateTime.utc(2026, 3),
              episodeTitle: 'One',
              podcastTitle: 'Alpha',
              enclosureUrl: 'https://cdn.example.com/1.mp3',
              updatedAt: DateTime.utc(2026, 3),
              deviceId: 'dev-1',
            ),
          );
      final row = await db.select(db.listeningHistory).getSingle();
      expect(row.imageUrl, '');
      expect(row.durationMs, 0);
      expect(row.publishedAt, isNull);
      expect(row.removed, isFalse);
    });

    test('migrates and validates against the exact v9 schema', () async {
      final (:db, before: _, columns: _) = await openV7();
      await verifier.migrateAndValidate(db, 9);
    });
  });

  group('v8 to v9 (listening statistics)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
      'sync_outbox',
      'setting_stamps',
      'sync_queue_retained',
      'podcast_playback_settings',
      'listening_history',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV8() async {
      final schema = await verifier.schemaAt(8);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
      INSERT INTO podcast_playback_settings VALUES ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO listening_history (feed_url, guid, listened_at,
        episode_title, podcast_title, enclosure_url, updated_at, device_id)
      VALUES ('$feedA','g1','2026-02-07T00:00:00.000Z','One','Alpha',
        'https://cdn.example.com/1.mp3','2026-02-07T00:00:00.000Z','dev-1');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v8 table', () async {
      final (:db, :before, :columns) = await openV8();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new table starts empty and works, with its defaults', () async {
      final (:db, before: _, columns: _) = await openV8();
      expect(await db.select(db.listeningStats).get(), isEmpty);
      await db
          .into(db.listeningStats)
          .insert(
            ListeningStatsCompanion.insert(
              day: '2026-03-04',
              feedUrl: feedA,
              deviceId: 'dev-1',
              updatedAt: DateTime.utc(2026, 3),
            ),
          );
      final row = await db.select(db.listeningStats).getSingle();
      expect(row.listenedMs, 0);
      expect(row.speedSavedMs, 0);
      expect(row.skipSavedMs, 0);
      // The same day, feed and device is one row; another device is another.
      await db
          .into(db.listeningStats)
          .insert(
            ListeningStatsCompanion.insert(
              day: '2026-03-04',
              feedUrl: feedA,
              deviceId: 'dev-2',
              updatedAt: DateTime.utc(2026, 3),
            ),
          );
      expect(await db.select(db.listeningStats).get(), hasLength(2));
      await expectLater(
        db
            .into(db.listeningStats)
            .insert(
              ListeningStatsCompanion.insert(
                day: '2026-03-04',
                feedUrl: feedA,
                deviceId: 'dev-1',
                updatedAt: DateTime.utc(2026, 3),
              ),
            ),
        throwsA(anything),
      );
    });

    test('migrates and validates against the exact v9 schema', () async {
      final (:db, before: _, columns: _) = await openV8();
      await verifier.migrateAndValidate(db, 9);
    });
  });

  group('v9 to v10 (archived episodes)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
      'sync_outbox',
      'setting_stamps',
      'sync_queue_retained',
      'podcast_playback_settings',
      'listening_history',
      'listening_stats',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV9() async {
      final schema = await verifier.schemaAt(9);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
      INSERT INTO podcast_playback_settings VALUES ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO listening_history (feed_url, guid, listened_at,
        episode_title, podcast_title, enclosure_url, updated_at, device_id)
      VALUES ('$feedA','g1','2026-02-07T00:00:00.000Z','One','Alpha',
        'https://cdn.example.com/1.mp3','2026-02-07T00:00:00.000Z','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, updated_at)
      VALUES ('2026-02-07','$feedA','dev-1',1000,200,30,'2026-02-07T00:00:00.000Z');
      INSERT INTO episode_states VALUES
        ('$feedA','g2',0,1,'2026-02-04T05:06:07.000Z','2026-02-04T05:06:07.000Z','dev-2');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v9 table', () async {
      final (:db, :before, :columns) = await openV9();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new episode_archive table exists, is empty and works', () async {
      final (:db, before: _, columns: _) = await openV9();
      expect(await db.select(db.episodeArchive).get(), isEmpty);
      final states = await db.select(db.episodeStates).get();
      expect(states, hasLength(2));
      await db
          .into(db.episodeArchive)
          .insert(
            EpisodeArchiveCompanion.insert(
              feedUrl: feedA,
              guid: 'g1',
              updatedAt: DateTime.utc(2026, 3),
              deviceId: 'dev-1',
            ),
          );
      final row = await db.select(db.episodeArchive).getSingle();
      expect(row.archived, isTrue);
      // The episode state is untouched.
      final g1 = await (db.select(
        db.episodeStates,
      )..where((s) => s.guid.equals('g1'))).getSingle();
      expect(g1.positionMs, 90000);
      expect(g1.played, isFalse);
    });

    test('migrates and validates against the exact v10 schema', () async {
      final (:db, before: _, columns: _) = await openV9();
      await verifier.migrateAndValidate(db, 10);
    });
  });

  group('v10 to v11 (smart lists)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
      'sync_outbox',
      'setting_stamps',
      'sync_queue_retained',
      'podcast_playback_settings',
      'listening_history',
      'listening_stats',
      'episode_archive',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV10() async {
      final schema = await verifier.schemaAt(10);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
      INSERT INTO podcast_playback_settings VALUES ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO listening_history (feed_url, guid, listened_at,
        episode_title, podcast_title, enclosure_url, updated_at, device_id)
      VALUES ('$feedA','g1','2026-02-07T00:00:00.000Z','One','Alpha',
        'https://cdn.example.com/1.mp3','2026-02-07T00:00:00.000Z','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, updated_at)
      VALUES ('2026-02-07','$feedA','dev-1',1000,200,30,'2026-02-07T00:00:00.000Z');
      INSERT INTO episode_states VALUES
        ('$feedA','g2',0,1,'2026-02-04T05:06:07.000Z','2026-02-04T05:06:07.000Z','dev-2');
      INSERT INTO episode_archive VALUES
        ('$feedA','g2',1,'2026-02-08T00:00:00.000Z','dev-2');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v10 table', () async {
      final (:db, :before, :columns) = await openV10();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new smart_lists table exists, is empty and works', () async {
      final (:db, before: _, columns: _) = await openV10();
      expect(await db.select(db.smartLists).get(), isEmpty);
      await db
          .into(db.smartLists)
          .insert(
            SmartListsCompanion.insert(
              id: '3f2504e0-4f89-41d3-9a0c-0305e82c3301',
              name: 'Morning',
              colour: 'sky',
              definitionJson: '{}',
              updatedAt: DateTime.utc(2026, 3),
              deviceId: 'dev-1',
            ),
          );
      final row = await db.select(db.smartLists).getSingle();
      expect(row.removed, isFalse);
      expect(row.name, 'Morning');
      // The rest is untouched.
      expect(await db.select(db.episodeArchive).get(), hasLength(1));
      expect(await db.select(db.episodeStates).get(), hasLength(2));
    });

    test('migrates and validates against the exact v11 schema', () async {
      final (:db, before: _, columns: _) = await openV10();
      await verifier.migrateAndValidate(db, 11);
    });
  });

  group('v11 to v12 (bookmarks)', () {
    const feedA = 'https://a.example.com/feed';
    const tables = [
      'podcasts',
      'episodes',
      'episode_states',
      'settings',
      'queue_items',
      'queue_meta',
      'downloads',
      'podcast_download_settings',
      'auto_download_decisions',
      'sync_outbox',
      'setting_stamps',
      'sync_queue_retained',
      'podcast_playback_settings',
      'listening_history',
      'listening_stats',
      'episode_archive',
      'smart_lists',
    ];

    Future<
      ({
        AppDatabase db,
        Map<String, List<Map<String, Object?>>> before,
        Map<String, List<String>> columns,
      })
    >
    openV11() async {
      final schema = await verifier.schemaAt(11);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
        device_id, revision, uses_credentials)
      VALUES ('$feedA','Alpha','episodic','2026-01-02T03:04:05.000Z',
        '2026-02-03T04:05:06.000Z','dev-1',2,0);
      INSERT INTO episodes (feed_url, guid, feed_index, title,
        enclosure_url, type)
      VALUES ('$feedA','g1',0,'One','https://cdn.example.com/1.mp3','full');
      INSERT INTO episode_states VALUES
        ('$feedA','g1',90000,0,NULL,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO settings VALUES ('device_id','0123456789abcdef0123456789abcdef'),
        ('playback_speed','1.5');
      INSERT INTO queue_items VALUES ('$feedA','g1',0,'2026-02-05T00:00:00.000Z');
      INSERT INTO queue_meta VALUES (1,'2026-02-06T00:00:00.000Z','dev-1');
      INSERT INTO downloads (feed_url, guid, local_path, state, created_at)
      VALUES ('$feedA','g1','abc.mp3','downloaded','2026-02-01T00:00:00.000Z');
      INSERT INTO podcast_download_settings (feed_url, auto_download)
      VALUES ('$feedA',1);
      INSERT INTO auto_download_decisions VALUES ('$feedA','g1','2026-02-01T00:00:00.000Z');
      INSERT INTO sync_outbox VALUES ('subscription','$feedA',4);
      INSERT INTO setting_stamps VALUES ('playback_speed','2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO sync_queue_retained VALUES ('$feedA','g1');
      INSERT INTO podcast_playback_settings VALUES ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO listening_history (feed_url, guid, listened_at,
        episode_title, podcast_title, enclosure_url, updated_at, device_id)
      VALUES ('$feedA','g1','2026-02-07T00:00:00.000Z','One','Alpha',
        'https://cdn.example.com/1.mp3','2026-02-07T00:00:00.000Z','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, updated_at)
      VALUES ('2026-02-07','$feedA','dev-1',1000,200,30,'2026-02-07T00:00:00.000Z');
      INSERT INTO episode_states VALUES
        ('$feedA','g2',0,1,'2026-02-04T05:06:07.000Z','2026-02-04T05:06:07.000Z','dev-2');
      INSERT INTO episode_archive VALUES
        ('$feedA','g2',1,'2026-02-08T00:00:00.000Z','dev-2');
      INSERT INTO smart_lists (id, name, colour, definition_json, removed,
        updated_at, device_id)
      VALUES ('3f2504e0-4f89-41d3-9a0c-0305e82c3301','Morning','sky','{}',0,
        '2026-02-09T00:00:00.000Z','dev-1');
    ''');
      List<Map<String, Object?>> rawRows(String table) => [
        for (final r in raw.select('SELECT * FROM $table ORDER BY rowid'))
          Map<String, Object?>.of(r),
      ];
      final columns = {
        for (final t in tables)
          t: [
            for (final r in raw.select('PRAGMA table_info($t)'))
              r['name']! as String,
          ],
      };
      final before = {for (final t in tables) t: rawRows(t)};
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return (db: db, before: before, columns: columns);
    }

    test('keeps every column of every row of every v11 table', () async {
      final (:db, :before, :columns) = await openV11();
      expect(await db.select(db.podcasts).get(), hasLength(1));
      for (final t in tables) {
        expect(before[t], isNotEmpty, reason: '$t has test data');
        final after = [
          for (final r
              in await db
                  .customSelect(
                    'SELECT ${columns[t]!.join(', ')} FROM $t ORDER BY rowid',
                  )
                  .get())
            Map<String, Object?>.of(r.data),
        ];
        expect(after, before[t], reason: 'every original column of $t');
      }
    });

    test('the new bookmarks table exists, is empty and works', () async {
      final (:db, before: _, columns: _) = await openV11();
      expect(await db.select(db.bookmarks).get(), isEmpty);
      await db
          .into(db.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              id: '3f2504e0-4f89-41d3-9a0c-0305e82c3302',
              feedUrl: feedA,
              guid: 'g1',
              positionMs: 61000,
              createdAt: DateTime.utc(2026, 3),
              updatedAt: DateTime.utc(2026, 3),
              deviceId: 'dev-1',
            ),
          );
      final row = await db.select(db.bookmarks).getSingle();
      expect(row.removed, isFalse);
      expect(row.note, '');
      expect(row.positionMs, 61000);
      // The rest is untouched.
      expect(await db.select(db.smartLists).get(), hasLength(1));
      expect(await db.select(db.episodeStates).get(), hasLength(2));
    });

    test('migrates and validates against the exact v12 schema', () async {
      final (:db, before: _, columns: _) = await openV11();
      await verifier.migrateAndValidate(db, 12);
    });
  });

  group('v12 to v13 (trim time saved, per-podcast effects)', () {
    const feedA = 'https://a.example.com/feed';

    Future<AppDatabase> openV12(List<Map<String, Object?>> before) async {
      final schema = await verifier.schemaAt(12);
      final raw = schema.rawDatabase;
      raw.execute('''
      INSERT INTO podcast_playback_settings VALUES
        ('$feedA',1.5,10,20,'2026-02-03T04:05:06.000Z','dev-1');
      INSERT INTO listening_stats (day, feed_url, device_id, listened_ms,
        speed_saved_ms, skip_saved_ms, updated_at)
      VALUES ('2026-02-07','$feedA','dev-1',1000,200,30,'2026-02-07T00:00:00.000Z');
    ''');
      for (final r in raw.select('SELECT * FROM listening_stats')) {
        before.add(Map<String, Object?>.of(r));
      }
      final db = AppDatabase(schema.newConnection());
      addTearDown(db.close);
      return db;
    }

    test('old rows keep their values; new columns default', () async {
      final before = <Map<String, Object?>>[];
      final db = await openV12(before);
      final stat = await db.select(db.listeningStats).getSingle();
      expect(stat.listenedMs, 1000);
      expect(stat.speedSavedMs, 200);
      expect(stat.skipSavedMs, 30);
      expect(stat.trimSavedMs, 0);
      final s = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(s.speed, 1.5);
      expect(s.skipIntroSeconds, 10);
      expect(s.skipOutroSeconds, 20);
      expect(s.trimLevel, isNull);
      expect(s.voiceBoost, isNull);
    });

    test('the new columns store values', () async {
      final db = await openV12(<Map<String, Object?>>[]);
      await db
          .update(db.listeningStats)
          .write(const ListeningStatsCompanion(trimSavedMs: Value(4000)));
      await db
          .update(db.podcastPlaybackSettings)
          .write(
            const PodcastPlaybackSettingsCompanion(
              trimLevel: Value('medium'),
              voiceBoost: Value(true),
            ),
          );
      expect(
        (await db.select(db.listeningStats).getSingle()).trimSavedMs,
        4000,
      );
      final s = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(s.trimLevel, 'medium');
      expect(s.voiceBoost, isTrue);
    });

    test('migrates and validates against the exact v15 schema', () async {
      final db = await openV12(<Map<String, Object?>>[]);
      await verifier.migrateAndValidate(db, 15);
    });
  });

  group('a pre-release v4 database without uses_credentials', () {
    // Pre-release builds wrote v4 before the column existed; the v3-to-v4
    // step never runs again for them, so opening repairs it.
    Future<AppDatabase> openPreRelease() async {
      final schema = await verifier.schemaAt(4);
      final raw = schema.rawDatabase;
      raw.execute('''
        INSERT INTO podcasts (feed_url, title, type, added_at, updated_at,
          device_id, revision, uses_credentials)
        VALUES ('https://private.example.com/feed', 'Private', 'episodic',
          '2026-01-02T03:04:05.000Z', '2026-01-02T03:04:05.000Z', 'dev-1', 3, 0);
        ALTER TABLE podcasts DROP COLUMN uses_credentials;
      ''');
      expect(
        raw.select('PRAGMA table_info(podcasts)').map((r) => r['name']),
        isNot(contains('uses_credentials')),
      );
      return AppDatabase(schema.newConnection());
    }

    test('opens as the exact v15 schema and keeps its rows', () async {
      final db = await openPreRelease();
      addTearDown(db.close);
      await verifier.migrateAndValidate(db, 15);
      final row = (await db.select(db.podcasts).get()).single;
      expect(row.title, 'Private');
      expect(row.revision, 3);
      expect(row.usesCredentials, isTrue);
    });

    test('a refresh still sends the login a pre-release build saved', () async {
      final db = await openPreRelease();
      addTearDown(db.close);
      final feed = Uri.parse('https://private.example.com/feed');
      final store = FakeCredentialStore()
        ..seed(feed, const FeedCredentials(username: 'u', password: 'p'));
      final requests = <http.BaseRequest>[];
      final repository = DriftPodcastRepository(
        db,
        FeedFetcher(
          client: MockClient((request) async {
            requests.add(request);
            return http.Response(
              '<?xml version="1.0"?><rss version="2.0"><channel>'
              '<title>Private</title></channel></rss>',
              200,
              headers: {'content-type': 'application/rss+xml'},
            );
          }),
          userAgent: 'test',
        ),
        credentialStore: store,
      );
      await repository.refresh(feed);
      expect(
        requests.single.headers['Authorization'],
        'Basic ${base64.encode(utf8.encode('u:p'))}',
      );
    });
  });
}
