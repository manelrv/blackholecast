import 'package:blackholecast/data/database/app_database.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;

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

  test('a fresh install creates exactly the v2 schema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await verifier.migrateAndValidate(db, 2);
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
}
