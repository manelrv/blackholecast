import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/archive_data_exporter.dart';
import 'package:blackholecast/data/export/archive_data_importer.dart';
import 'package:blackholecast/data/export/archive_import_reader.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/domain/data_export.dart';
import 'package:blackholecast/domain/data_import.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// T2 of `odd/tasks/data-export.md`: the import of the export ZIP validates
/// everything before writing anything, merges with the sync rule (newest
/// `(updatedAt, deviceId)` wins, a newer tombstone removes, nothing else is
/// deleted), queues the winners for sync and never creates episode rows.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  const feed = 'https://a.example.com/feed';
  const feed2 = 'https://b.example.com/feed';
  const folderId = 'd0000000-0000-4000-8000-000000000001';
  const listId = 'c0000000-0000-4000-8000-000000000001';
  const bookmarkId = 'b0000000-0000-4000-8000-000000000001';
  final t0 = DateTime.utc(2026, 10, 1);
  final t1 = DateTime.utc(2026, 11, 1, 10);
  final t2 = DateTime.utc(2026, 11, 2, 11);
  final exportedAt = DateTime.utc(2026, 12, 7, 9, 30);

  late Directory scratch;
  late AppDatabase srcDb;
  late GeneratedTranscriptStore srcStore;
  late FakeSyncServer server;
  late SyncDevice dst;
  late SyncEngine mergeEngine;
  late ArchiveDataImporter importer;
  late List<Uri> refreshed;

  ArchiveDataImporter makeImporter({DataImportLimits? limits}) {
    mergeEngine = SyncEngine.merging(
      db: dst.db,
      clock: () => dst.now,
      refreshFeed: (url) async => refreshed.add(url),
      onRemoteUnsubscribed: dst.podcasts.cleanUpRemoteUnsubscribe,
      generatedFiles: dst.files,
    );
    return ArchiveDataImporter(
      engine: mergeEngine,
      tempDirectory: () async =>
          Directory('${scratch.path}/tmp')..createSync(recursive: true),
      limits: limits ?? const DataImportLimits(),
      clock: () => dst.now,
    );
  }

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('import_test');
    srcDb = AppDatabase(NativeDatabase.memory());
    srcStore = GeneratedTranscriptStore(
      directory: () async => Directory('${scratch.path}/src_transcripts'),
    );
    server = FakeSyncServer(clock: () => dst.now);
    dst = SyncDevice(server, start: DateTime.utc(2026, 12, 7, 12));
    refreshed = [];
    importer = makeImporter();
  });
  tearDown(() async {
    await srcDb.close();
    await scratch.delete(recursive: true);
  });

  Future<Uint8List> export(AppDatabase db, GeneratedTranscriptStore store) =>
      ArchiveDataExporter(
        db: db,
        transcripts: store,
        tempDirectory: () async =>
            Directory('${scratch.path}/export_tmp')
              ..createSync(recursive: true),
        clock: () => exportedAt,
      ).export().then((e) => e.bytes);

  /// What this device holds, per exported document, minus what the import
  /// does not carry: episode titles (no episode rows are created) and the
  /// time the queue rows were added.
  Future<Map<String, Map<String, Object?>>> library(AppDatabase db) async {
    final docs = await buildExportDocuments(db, exportedAt);
    final copy = jsonDecode(jsonEncode(docs)) as Map<String, Object?>;
    for (final e in (copy['episodes.json'] as Map)['episodes'] as List) {
      (e as Map).remove('title');
    }
    for (final q in (copy['queue.json'] as Map)['items'] as List) {
      (q as Map).remove('addedAt');
    }
    return copy.cast<String, Map<String, Object?>>();
  }

  Future<Set<(String, String)>> outbox(AppDatabase db) async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  /// Every row of every table, as text: "byte-identical" means this does not
  /// change (settings and the outbox with their counters included).
  Future<Map<String, List<String>>> raw(AppDatabase db) async {
    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .get();
    final out = <String, List<String>>{};
    for (final t in tables) {
      final name = t.read<String>('name');
      final rows = await db.customSelect('SELECT * FROM "$name"').get();
      out[name] = [for (final r in rows) r.data.toString()]..sort();
    }
    return out;
  }

  /// One item of every kind, with values that depend on [v] and the stamp
  /// [at] by [device]; the keys are the same for every call.
  Future<void> seed(
    AppDatabase db, {
    required DateTime at,
    required String device,
    required int v,
    bool removed = false,
  }) async {
    for (final (url, title) in [(feed, 'Alpha $v'), (feed2, 'Beta $v')]) {
      await db
          .into(db.podcasts)
          .insertOnConflictUpdate(
            PodcastsCompanion.insert(
              feedUrl: url,
              title: title,
              type: 'episodic',
              addedAt: t0,
              removed: Value(removed),
              updatedAt: at,
              deviceId: device,
            ),
          );
    }
    await db
        .into(db.episodeStates)
        .insertOnConflictUpdate(
          EpisodeStatesCompanion.insert(
            feedUrl: feed,
            guid: 'ep-1',
            positionMs: Value(1000 * v),
            played: Value(v == 2),
            playedAt: Value(v == 2 ? at : null),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.episodeArchive)
        .insertOnConflictUpdate(
          EpisodeArchiveCompanion.insert(
            feedUrl: feed,
            guid: 'ep-1',
            archived: Value(v == 2),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.listeningHistory)
        .insertOnConflictUpdate(
          ListeningHistoryCompanion.insert(
            feedUrl: feed,
            guid: 'ep-1',
            listenedAt: at,
            episodeTitle: removed ? '' : 'Episode $v',
            podcastTitle: removed ? '' : 'Alpha $v',
            enclosureUrl: removed ? '' : 'https://a.example.com/$v.mp3',
            durationMs: Value(removed ? 0 : 60000 * v),
            removed: Value(removed),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.listeningStats)
        .insertOnConflictUpdate(
          ListeningStatsCompanion.insert(
            day: '2026-11-01',
            feedUrl: feed,
            deviceId: 'dev-stats',
            listenedMs: Value(1000 * v),
            speedSavedMs: Value(10 * v),
            updatedAt: at,
          ),
        );
    await db
        .into(db.bookmarks)
        .insertOnConflictUpdate(
          BookmarksCompanion.insert(
            id: bookmarkId,
            feedUrl: feed,
            guid: 'ep-1',
            positionMs: 5000 * v,
            note: Value('note $v'),
            createdAt: t0,
            removed: Value(removed),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db.delete(db.queueItems).go();
    for (final (i, guid) in [
      if (v == 1) ...['ep-1', 'ep-2'] else 'ep-3',
    ].indexed) {
      await db
          .into(db.queueItems)
          .insert(
            QueueItemsCompanion.insert(
              feedUrl: feed,
              guid: guid,
              position: i,
              addedAt: t0,
            ),
          );
    }
    await db
        .into(db.queueMeta)
        .insertOnConflictUpdate(
          QueueMetaCompanion.insert(
            id: const Value(1),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.smartLists)
        .insertOnConflictUpdate(
          SmartListsCompanion.insert(
            id: listId,
            name: 'List $v',
            colour: 'sky',
            definitionJson: jsonEncode(const SmartListDefinition().toJson()),
            removed: Value(removed),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.folders)
        .insertOnConflictUpdate(
          FoldersCompanion.insert(
            id: folderId,
            name: 'Folder $v',
            colour: 'sky',
            icon: 'news',
            position: v,
            removed: Value(removed),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.podcastFolders)
        .insertOnConflictUpdate(
          PodcastFoldersCompanion.insert(
            feedUrl: feed,
            folderId: Value(v == 1 ? folderId : null),
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: SyncedSettings.speed,
            value: '${1.0 + 0.5 * v}',
          ),
        );
    await db
        .into(db.settingStamps)
        .insertOnConflictUpdate(
          SettingStampsCompanion.insert(
            key: SyncedSettings.speed,
            updatedAt: at,
            deviceId: device,
          ),
        );
    await db
        .into(db.podcastPlaybackSettings)
        .insertOnConflictUpdate(
          PodcastPlaybackSettingsCompanion.insert(
            feedUrl: feed,
            speed: Value(1.0 + 0.5 * v),
            skipIntroSeconds: Value(5 * v),
            updatedAt: at,
            deviceId: device,
          ),
        );
  }

  String vtt(String text) => 'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n$text\n';
  final feedUri = Uri.parse(feed);

  /// A generated transcript of [guid] in [db], its file in [putFile] when
  /// given.
  Future<GeneratedTranscriptRow> seedTranscript(
    AppDatabase db,
    String guid,
    String text, {
    required DateTime at,
    required String device,
    bool removed = false,
    Future<void> Function(Uint8List bytes)? putFile,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(vtt(text)));
    await putFile?.call(bytes);
    final id = generatedTranscriptId(feedUri, guid);
    await db
        .into(db.generatedTranscripts)
        .insertOnConflictUpdate(
          GeneratedTranscriptsCompanion.insert(
            id: id,
            feedUrl: feed,
            guid: guid,
            language: const Value('en'),
            model: const Value('base'),
            size: bytes.length,
            sha256: transcriptSha256(bytes),
            createdAt: t0,
            removed: Value(removed),
            updatedAt: at,
            deviceId: device,
            originDeviceId: Value(device),
            downloaded: Value(!removed),
          ),
        );
    return (db.select(
      db.generatedTranscripts,
    )..where((t) => t.id.equals(id))).getSingle();
  }

  Future<void> srcTranscript(String guid, String text, DateTime at) =>
      seedTranscript(
        srcDb,
        guid,
        text,
        at: at,
        device: 'dev-src',
        putFile: (bytes) async {
          expect(await srcStore.write(feedUri, guid, bytes), isTrue);
        },
      );

  Future<void> seedEpisodeRow(AppDatabase db) => db
      .into(db.episodes)
      .insert(
        EpisodesCompanion.insert(
          feedUrl: feed,
          guid: 'ep-1',
          feedIndex: 0,
          title: 'Episode one',
          enclosureUrl: 'https://a.example.com/1.mp3',
          type: 'full',
        ),
      );

  Future<DataImportSummary> importArchive(Uint8List zip) =>
      importer.import(zip);

  // --- archive helpers --------------------------------------------------------

  Map<String, List<int>> unzip(Uint8List zip) => {
    for (final f in ZipDecoder().decodeBytes(zip).files.where((f) => f.isFile))
      f.name: f.readBytes()!,
  };

  Uint8List zip(Map<String, List<int>> files) {
    final archive = Archive();
    for (final e in files.entries) {
      archive.addFile(ArchiveFile.bytes(e.key, e.value));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Map<String, List<int>> edited(
    Map<String, List<int>> files,
    String name,
    void Function(Map<String, Object?> doc) change,
  ) {
    final doc = jsonDecode(utf8.decode(files[name]!)) as Map<String, Object?>;
    change(doc);
    return {...files, name: utf8.encode(jsonEncode(doc))};
  }

  /// A complete valid archive: every kind, newer than what [dst] holds, and
  /// one transcript.
  Future<Map<String, List<int>>> validFiles() async {
    await seed(srcDb, at: t2, device: 'dev-src', v: 2);
    await srcTranscript('ep-1', 'hello', t2);
    return unzip(await export(srcDb, srcStore));
  }

  const documentNames = [
    'subscriptions.json',
    'episodes.json',
    'history.json',
    'stats.json',
    'bookmarks.json',
    'queue.json',
    'lists.json',
    'folders.json',
    'settings.json',
  ];

  group('round trip', () {
    test('an export imported into an empty library reproduces the data, '
        'without a session and without creating episode rows', () async {
      await seed(srcDb, at: t2, device: 'dev-src', v: 1);
      await seedEpisodeRow(srcDb);
      await srcTranscript('ep-1', 'hello world', t2);
      final zip = await export(srcDb, srcStore);

      final summary = await importArchive(zip);

      final want = await library(srcDb);
      final got = await library(dst.db);
      for (final name in [...documentNames]) {
        expect(got[name], want[name], reason: name);
      }
      // The transcript: its row (stamp of the exporting device) and its text.
      expect(
        (await dst.db.select(dst.db.generatedTranscripts).getSingle()).deviceId,
        'dev-src',
      );
      expect(dst.files.text(feedUri, 'ep-1'), vtt('hello world'));
      expect(
        (await dst.db.select(dst.db.generatedTranscripts).getSingle())
            .downloaded,
        isTrue,
      );
      // State only, as sync: no episode rows.
      expect(await dst.db.select(dst.db.episodes).get(), isEmpty);
      expect(summary.counts, isNotEmpty);
    });

    test('stats keep the device they were counted on', () async {
      await seed(srcDb, at: t2, device: 'dev-src', v: 1);
      final summary = await importArchive(await export(srcDb, srcStore));
      final row = await dst.db.select(dst.db.listeningStats).getSingle();
      expect(row.deviceId, 'dev-stats');
      // Another device's counters stay local, and the summary says so.
      expect(summary.statsFromOtherDevices, isTrue);
      expect(row.deviceId, isNot(await dst.db.deviceId()));
      expect(row.listenedMs, 1000);
    });

    test('feeds that are new here are fetched by the normal refresh', () async {
      await seed(srcDb, at: t2, device: 'dev-src', v: 1);
      await importArchive(await export(srcDb, srcStore));
      await mergeEngine.refreshesDone;
      expect(refreshed.map((u) => u.toString()).toSet(), {feed, feed2});
    });

    test('importing it again changes nothing and queues nothing', () async {
      await seed(srcDb, at: t2, device: 'dev-src', v: 1);
      await srcTranscript('ep-1', 'hello', t2);
      final zip = await export(srcDb, srcStore);
      await importArchive(zip);
      await dst.db.delete(dst.db.syncOutbox).go();
      final before = await library(dst.db);

      final again = await importArchive(zip);

      expect(await library(dst.db), before);
      expect(await outbox(dst.db), isEmpty);
      expect(again.added, 0);
      expect(again.updated, 0);
      expect(again.skipped, greaterThan(0));
    });
  });

  group('merge: the newest stamp wins, per type', () {
    for (final name in documentNames) {
      test('$name: a newer archive replaces the local items', () async {
        await seed(dst.db, at: t1, device: 'dev-local', v: 1);
        await seed(srcDb, at: t2, device: 'dev-src', v: 2);
        final zip = await export(srcDb, srcStore);

        await importArchive(zip);

        expect(
          (await library(dst.db))[name],
          (await library(srcDb))[name],
          reason: name,
        );
      });

      test('$name: a newer local item is kept', () async {
        await seed(dst.db, at: t2, device: 'dev-local', v: 2);
        await seed(srcDb, at: t1, device: 'dev-src', v: 1);
        final zip = await export(srcDb, srcStore);
        final before = (await library(dst.db))[name];

        await importArchive(zip);

        expect((await library(dst.db))[name], before, reason: name);
      });
    }

    test('a tie on the time goes to the greater device id', () async {
      await seed(dst.db, at: t1, device: 'dev-b', v: 1);
      await seed(srcDb, at: t1, device: 'dev-a', v: 2);
      await importArchive(await export(srcDb, srcStore));
      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).note,
        'note 1',
      );

      await dst.db.delete(dst.db.bookmarks).go();
      await seed(dst.db, at: t1, device: 'dev-a', v: 1);
      await seed(srcDb, at: t1, device: 'dev-b', v: 2);
      await importArchive(await export(srcDb, srcStore));
      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).note,
        'note 2',
      );
    });

    test('a generated transcript newer here is kept with its text', () async {
      await srcTranscript('ep-1', 'from the file', t1);
      await seedTranscript(
        dst.db,
        'ep-1',
        'local text',
        at: t2,
        device: 'dev-local',
        putFile: (b) async => dst.files.write(feedUri, 'ep-1', b),
      );
      final summary = await importArchive(await export(srcDb, srcStore));
      expect(dst.files.text(feedUri, 'ep-1'), vtt('local text'));
      expect(summary.counts[DataImportType.transcripts]!.skipped, 1);
    });

    test('a newer archive transcript replaces the local one', () async {
      await srcTranscript('ep-1', 'from the file', t2);
      await seedTranscript(
        dst.db,
        'ep-1',
        'local text',
        at: t1,
        device: 'dev-local',
        putFile: (b) async => dst.files.write(feedUri, 'ep-1', b),
      );
      final summary = await importArchive(await export(srcDb, srcStore));
      expect(dst.files.text(feedUri, 'ep-1'), vtt('from the file'));
      expect(summary.counts[DataImportType.transcripts]!.updated, 1);
    });

    test(
      'a local deletion of the transcript that is newer stays deleted',
      () async {
        await srcTranscript('ep-1', 'from the file', t1);
        await seedTranscript(
          dst.db,
          'ep-1',
          'gone',
          at: t2,
          device: 'dev-local',
          removed: true,
        );
        await importArchive(await export(srcDb, srcStore));
        expect(dst.files.kept, isEmpty);
        final row = await dst.db
            .select(dst.db.generatedTranscripts)
            .getSingle();
        expect(row.removed, isTrue);
      },
    );

    test(
      'a transcript text that cannot be saved is counted, the rest is merged',
      () async {
        await seed(srcDb, at: t2, device: 'dev-src', v: 1);
        await srcTranscript('ep-1', 'hello', t2);
        dst.files.failWrites = true;
        final summary = await importArchive(await export(srcDb, srcStore));
        expect(summary.transcriptFilesFailed, 1);
        expect(await dst.db.select(dst.db.bookmarks).get(), hasLength(1));
      },
    );
  });

  group('removals', () {
    test('a newer tombstone in the archive removes, like sync', () async {
      await seed(dst.db, at: t1, device: 'dev-local', v: 1);
      await seed(srcDb, at: t2, device: 'dev-src', v: 1, removed: true);

      final summary = await importArchive(await export(srcDb, srcStore));

      expect(
        (await dst.db.select(dst.db.podcasts).get()).every((p) => p.removed),
        isTrue,
      );
      expect((await dst.db.select(dst.db.bookmarks).getSingle()).removed, true);
      expect(
        (await dst.db.select(dst.db.listeningHistory).getSingle()).removed,
        true,
      );
      expect(
        (await dst.db.select(dst.db.smartLists).getSingle()).removed,
        true,
      );
      expect((await dst.db.select(dst.db.folders).getSingle()).removed, true);
      // The unsubscribed podcasts' downloads are cleaned up as for sync.
      expect(dst.unsubscribed.map((u) => u.toString()).toSet(), {feed, feed2});
      expect(summary.updated, greaterThan(0));
      // Every kind, tombstones included, reads as the exporting device's;
      // but for the queue: an unsubscribed podcast's entries go, as in sync.
      final want = await library(srcDb);
      final got = await library(dst.db);
      for (final name in documentNames.where((n) => n != 'queue.json')) {
        expect(got[name], want[name], reason: name);
      }
      expect(await dst.db.select(dst.db.queueItems).get(), isEmpty);
    });

    test('an older tombstone in the archive removes nothing', () async {
      await seed(dst.db, at: t2, device: 'dev-local', v: 1);
      await seed(srcDb, at: t1, device: 'dev-src', v: 1, removed: true);
      final before = await library(dst.db);

      await importArchive(await export(srcDb, srcStore));

      expect(await library(dst.db), before);
      expect(dst.unsubscribed, isEmpty);
    });

    test('what the archive does not carry is never deleted', () async {
      await seed(dst.db, at: t1, device: 'dev-local', v: 1);
      await dst.db
          .into(dst.db.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: 'https://only-here.example.com/feed',
              title: 'Only here',
              type: 'episodic',
              addedAt: t0,
              updatedAt: t1,
              deviceId: 'dev-local',
            ),
          );
      await dst.db
          .into(dst.db.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              id: 'b0000000-0000-4000-8000-000000000002',
              feedUrl: feed,
              guid: 'ep-9',
              positionMs: 1,
              createdAt: t0,
              updatedAt: t1,
              deviceId: 'dev-local',
            ),
          );
      await seedTranscript(
        dst.db,
        'ep-local',
        'mine',
        at: t1,
        device: 'dev-local',
        putFile: (b) async => dst.files.write(feedUri, 'ep-local', b),
      );
      // The archive has a tiny library of its own.
      await srcDb
          .into(srcDb.podcasts)
          .insert(
            PodcastsCompanion.insert(
              feedUrl: feed2,
              title: 'Elsewhere',
              type: 'episodic',
              addedAt: t0,
              updatedAt: t2,
              deviceId: 'dev-src',
            ),
          );

      await importArchive(await export(srcDb, srcStore));

      final podcasts = await dst.db.select(dst.db.podcasts).get();
      expect(podcasts.where((p) => !p.removed).map((p) => p.feedUrl).toSet(), {
        feed,
        feed2,
        'https://only-here.example.com/feed',
      });
      expect(await dst.db.select(dst.db.bookmarks).get(), hasLength(2));
      expect(dst.files.text(feedUri, 'ep-local'), vtt('mine'));
      expect(dst.unsubscribed, isEmpty);
    });
  });

  group('sync', () {
    test('the winners are queued with their imported stamps and reach '
        'the account on the next sync', () async {
      // Signed in and already synced: the first sync would queue everything.
      await dst.sync();
      expect(await dst.outbox(), isEmpty);
      await seed(srcDb, at: t2, device: 'dev-src', v: 1);
      await srcTranscript('ep-1', 'hello', t2);

      await importArchive(await export(srcDb, srcStore));

      final queued = await dst.outbox();
      expect(queued, {
        (SyncKind.subscription, feed),
        (SyncKind.subscription, feed2),
        (SyncKind.episodeState, episodeStateKey(feed, 'ep-1')),
        (SyncKind.episodeArchive, episodeStateKey(feed, 'ep-1')),
        (SyncKind.history, episodeStateKey(feed, 'ep-1')),
        (SyncKind.bookmark, bookmarkId),
        (SyncKind.queue, ''),
        (SyncKind.smartList, listId),
        (SyncKind.folder, folderId),
        (SyncKind.podcastFolder, feed),
        (SyncKind.setting, SyncedSettings.speed),
        (SyncKind.podcastSettings, feed),
        (SyncKind.generatedTranscript, generatedTranscriptId(feedUri, 'ep-1')),
        // The counters belong to 'dev-stats', not to this device: only a
        // device's own counters are ever sent, so they are not queued.
      });

      await dst.sync();
      expect(await dst.outbox(), isEmpty);

      // Another device of the account merges them with the original stamps.
      final other = SyncDevice(server, start: dst.now);
      await other.sync();
      final want = await library(dst.db);
      final got = await library(other.db);
      // The new subscriptions were refreshed on the other device, which
      // names them after their feed.
      for (final doc in [want, got]) {
        for (final s in doc['subscriptions.json']!['subscriptions'] as List) {
          (s as Map).remove('title');
        }
      }
      for (final name in documentNames.where((n) => n != 'stats.json')) {
        expect(got[name], want[name], reason: name);
      }
      expect(
        (await other.db.select(other.db.bookmarks).getSingle()).deviceId,
        'dev-src',
      );
    });

    test('items that lose the merge are not queued', () async {
      await seed(dst.db, at: t2, device: 'dev-local', v: 2);
      await dst.db.delete(dst.db.syncOutbox).go();
      await seed(srcDb, at: t1, device: 'dev-src', v: 1);

      await importArchive(await export(srcDb, srcStore));

      expect(await outbox(dst.db), isEmpty);
    });
  });

  group('summary', () {
    test('counts added, updated and skipped per type', () async {
      await seed(srcDb, at: t2, device: 'dev-src', v: 1);
      final zip = await export(srcDb, srcStore);

      final first = await importArchive(zip);
      expect(first.counts[DataImportType.subscriptions]!.added, 2);
      expect(first.counts[DataImportType.episodes]!.added, 2);
      expect(first.counts[DataImportType.history]!.added, 1);
      expect(first.counts[DataImportType.stats]!.added, 1);
      expect(first.counts[DataImportType.bookmarks]!.added, 1);
      expect(first.counts[DataImportType.queue]!.added, 1);
      expect(first.counts[DataImportType.smartLists]!.added, 1);
      expect(first.counts[DataImportType.folders]!.added, 2);
      expect(first.counts[DataImportType.settings]!.added, 2);
      expect(first.counts.containsKey(DataImportType.transcripts), isFalse);
      expect(first.skipped, 0);

      final again = await importArchive(zip);
      expect(again.counts[DataImportType.bookmarks]!.skipped, 1);
      expect(again.added + again.updated, 0);

      // A newer export replaces: updated.
      await seed(srcDb, at: DateTime.utc(2026, 11, 3), device: 'dev-src', v: 2);
      final newer = await importArchive(await export(srcDb, srcStore));
      expect(newer.counts[DataImportType.bookmarks]!.updated, 1);
      expect(newer.counts[DataImportType.subscriptions]!.updated, 2);
      expect(newer.added, 0);
    });
  });

  group('stamps in the future are clamped to the import moment', () {
    final now = DateTime.utc(2026, 12, 7, 12);
    final nextYear = now.add(const Duration(days: 365));

    test('an item a year ahead does not beat a local item edited after '
        'the import moment', () async {
      await seed(
        dst.db,
        at: now.add(const Duration(seconds: 1)),
        device: 'dev-local',
        v: 1,
      );
      await seed(srcDb, at: nextYear, device: 'dev-src', v: 2);
      final before = await library(dst.db);

      final summary = await importArchive(await export(srcDb, srcStore));

      expect(await library(dst.db), before);
      expect(summary.added + summary.updated, 0);
    });

    test('a clamped item still wins over an older local one, with the '
        'import moment as its stamp', () async {
      await seed(
        dst.db,
        at: now.subtract(const Duration(minutes: 1)),
        device: 'dev-local',
        v: 1,
      );
      await seed(srcDb, at: nextYear, device: 'dev-src', v: 2);

      await importArchive(await export(srcDb, srcStore));

      final docs = await library(dst.db);
      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).note,
        'note 2',
      );
      // Every stamp of every kind is at most the import moment.
      var stamps = 0;
      void walk(Object? node) {
        if (node is Map) {
          for (final e in node.entries) {
            if ((e.key == 'updatedAt' || e.key == 'archivedUpdatedAt') &&
                e.value != null) {
              stamps++;
              expect(e.value, now.toIso8601String(), reason: '$node');
            }
            walk(e.value);
          }
        } else if (node is List) {
          node.forEach(walk);
        }
      }

      walk(docs);
      expect(stamps, greaterThan(10));
    });

    test('re-import preserves a real edit within the clamp window', () async {
      await seed(srcDb, at: nextYear, device: 'dev-src', v: 2);
      final zip = await export(srcDb, srcStore);
      await importArchive(zip);
      // A normal edit 30 seconds later, stamped by the repository.
      dst.now = now.add(const Duration(seconds: 30));
      await dst.bookmarks.setNote(bookmarkId, 'edited');
      await dst.db.delete(dst.db.syncOutbox).go();
      final before = await raw(dst.db);

      dst.now = now.add(const Duration(days: 1));
      final again = await importArchive(zip);

      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).note,
        'edited',
      );
      expect(await raw(dst.db), before);
      expect(await outbox(dst.db), isEmpty);
      expect(again.added + again.updated, 0);
    });

    test('the bound is in the clock the repositories stamp with: a real '
        'edit 30 s after the import wins with a -60 s clock offset', () async {
      await dst.db
          .into(dst.db.settings)
          .insert(
            SettingsCompanion.insert(
              key: SyncKeys.clockOffsetMs,
              value: '-60000',
            ),
          );
      await seed(srcDb, at: nextYear, device: 'dev-src', v: 2);
      final zip = await export(srcDb, srcStore);
      await importArchive(zip);
      dst.now = now.add(const Duration(seconds: 30));
      await dst.bookmarks.setNote(bookmarkId, 'edited');
      await dst.db.delete(dst.db.syncOutbox).go();
      final before = await raw(dst.db);

      dst.now = now.add(const Duration(days: 1));
      final again = await importArchive(zip);

      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).note,
        'edited',
      );
      expect(await raw(dst.db), before);
      expect(await outbox(dst.db), isEmpty);
      expect(again.added + again.updated, 0);
    });

    test('items stamped at or before the import moment are untouched; one a '
        'minute ahead is clamped to it', () async {
      final past = now.subtract(const Duration(minutes: 1));
      await seed(dst.db, at: t1, device: 'dev-local', v: 1);
      await seed(srcDb, at: past, device: 'dev-src', v: 2);
      await importArchive(await export(srcDb, srcStore));
      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).updatedAt.toUtc(),
        past,
      );

      await dst.db.delete(dst.db.bookmarks).go();
      await seed(
        srcDb,
        at: now.add(const Duration(minutes: 1)),
        device: 'dev-src',
        v: 2,
      );
      await importArchive(await export(srcDb, srcStore));
      expect(
        (await dst.db.select(dst.db.bookmarks).getSingle()).updatedAt.toUtc(),
        now,
      );
    });
  });

  group('S5: an identifier the export removed', () {
    const raw1 = 'https://user1:SECRET-ONE@cdn.example.com/a.mp3';
    const raw2 = 'https://user2:SECRET-TWO@cdn.example.com/a.mp3';
    const clean = 'https://cdn.example.com/a.mp3';
    const bookmark2 = 'b0000000-0000-4000-8000-000000000002';

    Future<DataExport> exportSrc() => ArchiveDataExporter(
      db: srcDb,
      transcripts: srcStore,
      tempDirectory: () async =>
          Directory('${scratch.path}/export_tmp')..createSync(recursive: true),
      clock: () => exportedAt,
    ).export();

    /// Every kind of data for [guid] in the source library.
    Future<void> credentialed(
      String guid, {
      String bookmark = bookmark2,
    }) async {
      await srcDb
          .into(srcDb.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: feed,
              guid: guid,
              positionMs: const Value(777),
              updatedAt: t2,
              deviceId: 'dev-src',
            ),
          );
      await srcDb
          .into(srcDb.episodeArchive)
          .insert(
            EpisodeArchiveCompanion.insert(
              feedUrl: feed,
              guid: guid,
              updatedAt: t2,
              deviceId: 'dev-src',
            ),
          );
      await srcDb
          .into(srcDb.listeningHistory)
          .insert(
            ListeningHistoryCompanion.insert(
              feedUrl: feed,
              guid: guid,
              listenedAt: t2,
              episodeTitle: 'E',
              podcastTitle: 'P',
              enclosureUrl: 'https://cdn.example.com/a.mp3',
              updatedAt: t2,
              deviceId: 'dev-src',
            ),
          );
      await srcDb
          .into(srcDb.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              id: bookmark,
              feedUrl: feed,
              guid: guid,
              positionMs: 9,
              note: const Value('from the file'),
              createdAt: t0,
              updatedAt: t2,
              deviceId: 'dev-src',
            ),
          );
      await seedTranscript(
        srcDb,
        guid,
        'transcript text',
        at: t2,
        device: 'dev-src',
        putFile: (b) async {
          await srcStore.write(feedUri, guid, b);
        },
      );
    }

    Future<void> queueOf(List<String> guids) async {
      await srcDb.delete(srcDb.queueItems).go();
      for (final (i, g) in guids.indexed) {
        await srcDb
            .into(srcDb.queueItems)
            .insert(
              QueueItemsCompanion.insert(
                feedUrl: feed,
                guid: g,
                position: i,
                addedAt: t0,
              ),
            );
      }
      await srcDb
          .into(srcDb.queueMeta)
          .insertOnConflictUpdate(
            QueueMetaCompanion.insert(
              id: const Value(1),
              updatedAt: t2,
              deviceId: 'dev-src',
            ),
          );
    }

    test(
      'two identities that differ only by credentials do not make the '
      'archive unimportable (queue, transcripts), and no secret is in it',
      () async {
        await credentialed(raw1);
        await credentialed(
          raw2,
          bookmark: 'b0000000-0000-4000-8000-000000000003',
        );
        await queueOf([raw1, raw2, 'ep-1']);
        final out = await exportSrc();
        expect(out.redactions.single.episodes, 2);
        final files = unzip(out.bytes);
        for (final e in files.entries) {
          expect(e.key, isNot(contains('SECRET')));
          expect(
            utf8.decode(e.value, allowMalformed: true),
            isNot(contains('SECRET')),
          );
        }

        final summary = await importArchive(out.bytes);

        expect(
          await dst.db.select(dst.db.queueItems).get(),
          isEmpty, // a queue with a marked entry is not merged at all
        );
        expect(summary.notImportable, greaterThan(0));
      },
    );

    test(
      'every item with such an identifier is skipped and counted per '
      'type, never written, never queued; the others import in order',
      () async {
        await seed(srcDb, at: t2, device: 'dev-src', v: 1);
        await credentialed(raw1);
        await queueOf(['ep-1', raw1, 'ep-2']);
        final out = await exportSrc();

        final summary = await importArchive(out.bytes);

        Future<List<String>> guids() async => [
          for (final r in await dst.db.select(dst.db.episodeStates).get())
            r.guid,
          for (final r in await dst.db.select(dst.db.episodeArchive).get())
            r.guid,
          for (final r in await dst.db.select(dst.db.listeningHistory).get())
            r.guid,
          for (final r in await dst.db.select(dst.db.bookmarks).get()) r.guid,
          for (final r in await dst.db.select(dst.db.queueItems).get()) r.guid,
          for (final r
              in await dst.db.select(dst.db.generatedTranscripts).get())
            r.guid,
        ];
        expect(
          (await guids()).where((g) => g.startsWith('redacted:')),
          isEmpty,
        );
        // The queue holds a marked entry, so it is not merged at all.
        expect(await dst.db.select(dst.db.queueItems).get(), isEmpty);
        expect(dst.files.kept, isEmpty);
        for (final (kind, key) in await outbox(dst.db)) {
          expect(key, isNot(contains('redacted:')), reason: kind);
          expect(kind, isNot(SyncKind.generatedTranscript));
        }
        int skipped(DataImportType t) => summary.counts[t]?.notImportable ?? 0;
        expect(skipped(DataImportType.episodes), 2);
        expect(skipped(DataImportType.history), 1);
        expect(skipped(DataImportType.bookmarks), 1);
        expect(skipped(DataImportType.queue), 3); // every entry of the queue
        expect(skipped(DataImportType.transcripts), 1);
        expect(summary.notImportable, 8);
        expect(summary.counts[DataImportType.transcripts]?.total ?? 0, 0);
        // The rest merged as usual.
        expect(summary.counts[DataImportType.bookmarks]!.added, 1);
      },
    );

    test('a removed identifier never touches the local bookmark with the '
        'same UUID', () async {
      await credentialed(raw1);
      await dst.db
          .into(dst.db.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              id: bookmark2,
              feedUrl: feed,
              guid: 'ep-real',
              positionMs: 1,
              note: const Value('mine'),
              createdAt: t0,
              updatedAt: t0,
              deviceId: 'dev-local',
            ),
          );
      await dst.db.delete(dst.db.syncOutbox).go();
      final before = await raw(dst.db);

      await importArchive((await exportSrc()).bytes);

      final row = await dst.db.select(dst.db.bookmarks).getSingle();
      expect((row.guid, row.note), ('ep-real', 'mine'));
      expect(await outbox(dst.db), isEmpty);
      expect(await raw(dst.db), before);
    });

    test('a newer queue with a marked entry never changes the local queue: '
        'marker-only, and mixed with a normal entry', () async {
      await seed(dst.db, at: t1, device: 'dev-local', v: 1);
      final before = (await library(dst.db))['queue.json'];
      expect((before!['items'] as List), isNotEmpty);
      for (final guids in [
        ['redacted:00000000000000000000000000000004'],
        ['ep-9', 'redacted:00000000000000000000000000000004'],
      ]) {
        await srcDb.delete(srcDb.queueItems).go();
        await queueOf(guids);
        await dst.db.delete(dst.db.syncOutbox).go();

        final summary = await importArchive((await exportSrc()).bytes);

        expect((await library(dst.db))['queue.json'], before);
        expect(
          summary.counts[DataImportType.queue]!.notImportable,
          guids.length,
        );
        expect(summary.counts[DataImportType.queue]!.total, 0);
        expect(
          (await outbox(dst.db)).where((e) => e.$1 == SyncKind.queue),
          isEmpty,
        );
      }
      // Without a marker the whole-list newest-wins rule is unchanged.
      await queueOf(['ep-9']);
      await importArchive((await exportSrc()).bytes);
      expect(
        (await dst.db.select(dst.db.queueItems).get()).map((q) => q.guid),
        ['ep-9'],
      );
    });

    test('a removed identifier never overwrites the state of a real episode '
        'with the same URL without credentials', () async {
      await credentialed(raw1);
      await dst.db
          .into(dst.db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: feed,
              guid: clean,
              positionMs: const Value(5),
              updatedAt: t0,
              deviceId: 'dev-local',
            ),
          );

      await importArchive((await exportSrc()).bytes);

      final row = await dst.db.select(dst.db.episodeStates).getSingle();
      expect((row.guid, row.positionMs, row.deviceId), (clean, 5, 'dev-local'));
    });
  });

  group('refused archives write nothing', () {
    late Map<String, List<int>> files;
    late Map<String, Map<String, Object?>> beforeLibrary;
    late Set<(String, String)> beforeOutbox;
    late Set<String> beforeFiles;
    late Map<String, List<String>> beforeRaw;
    late Map<String, Uint8List> beforeFileBytes;

    setUp(() async {
      // Local data older than the archive: a partial merge would show.
      await seed(dst.db, at: t1, device: 'dev-local', v: 1);
      await seedTranscript(
        dst.db,
        'ep-local',
        'mine',
        at: t1,
        device: 'dev-local',
        putFile: (b) async => dst.files.write(feedUri, 'ep-local', b),
      );
      files = await validFiles();
      beforeLibrary = await library(dst.db);
      beforeOutbox = await outbox(dst.db);
      beforeFiles = dst.files.kept.keys.toSet();
      beforeRaw = await raw(dst.db);
      beforeFileBytes = Map.of(dst.files.kept);
    });

    Future<void> refused(
      Uint8List zip,
      DataImportFailure failure, {
      String? file,
      DataImporter? with_,
    }) async {
      await expectLater(
        (with_ ?? importer).import(zip),
        throwsA(
          isA<DataImportException>()
              .having((e) => e.failure, 'failure', failure)
              .having((e) => e.file, 'file', file),
        ),
      );
      expect(await library(dst.db), beforeLibrary);
      expect(await outbox(dst.db), beforeOutbox);
      expect(dst.files.kept.keys.toSet(), beforeFiles);
      // Byte-identical: every row of every table (the device id, the outbox
      // generations and the other counters included) and every file.
      expect(await raw(dst.db), beforeRaw);
      expect(dst.files.kept, beforeFileBytes);
      expect(
        await dst.db.select(dst.db.generatedTranscripts).get(),
        hasLength(1),
      );
      expect(await dst.db.select(dst.db.episodes).get(), isEmpty);
      // The scratch directory of the staged transcripts is gone.
      final tmp = Directory('${scratch.path}/tmp');
      expect(tmp.existsSync() ? tmp.listSync() : [], isEmpty);
    }

    test(
      'the valid archive itself imports (the cases below break it)',
      () async {
        final summary = await importArchive(zip(files));
        expect(summary.added + summary.updated, greaterThan(0));
      },
    );

    test('not a ZIP', () async {
      await refused(
        Uint8List.fromList(utf8.encode('definitely not a zip')),
        DataImportFailure.unreadable,
      );
    });

    test('a truncated ZIP', () async {
      final bytes = zip(files);
      await refused(
        Uint8List.sublistView(bytes, 0, bytes.length ~/ 2),
        DataImportFailure.unreadable,
      );
    });

    test('a ZIP that is not an export', () async {
      await refused(
        zip({'notes.txt': utf8.encode('hello')}),
        DataImportFailure.notAnExport,
      );
    });

    test('a file of the export is missing', () async {
      await refused(
        zip({...files}..remove('stats.json')),
        DataImportFailure.malformed,
        file: 'stats.json',
      );
    });

    test('a JSON file that does not parse', () async {
      await refused(
        zip({...files, 'history.json': utf8.encode('{"formatVersion": 1,')}),
        DataImportFailure.malformed,
        file: 'history.json',
      );
    });

    test('a newer formatVersion, even next to a shape this build does not '
        'know', () async {
      var next = edited(files, 'settings.json', (d) {
        d['formatVersion'] = exportFormatVersion + 1;
        d.remove('settings');
      });
      await refused(
        zip(next),
        DataImportFailure.unsupportedVersion,
        file: 'settings.json',
      );
      next = edited(files, 'queue.json', (d) => d['formatVersion'] = 99);
      await refused(
        zip(next),
        DataImportFailure.unsupportedVersion,
        file: 'queue.json',
      );
    });

    test('a formatVersion that is not a version', () async {
      for (final bad in [0, '1', null]) {
        await refused(
          zip(edited(files, 'folders.json', (d) => d['formatVersion'] = bad)),
          DataImportFailure.malformed,
          file: 'folders.json',
        );
      }
    });

    test('an item without a required key', () async {
      await refused(
        zip(
          edited(files, 'bookmarks.json', (d) {
            ((d['bookmarks'] as List).first as Map).remove('note');
          }),
        ),
        DataImportFailure.malformed,
        file: 'bookmarks.json',
      );
    });

    test('an item with a value of the wrong type', () async {
      await refused(
        zip(
          edited(files, 'history.json', (d) {
            ((d['history'] as List).first as Map)['durationMs'] = 'long';
          }),
        ),
        DataImportFailure.malformed,
        file: 'history.json',
      );
    });

    test('a time that is not UTC ISO 8601', () async {
      await refused(
        zip(
          edited(files, 'subscriptions.json', (d) {
            ((d['subscriptions'] as List).first as Map)['updatedAt'] =
                '2026-11-02 11:00';
          }),
        ),
        DataImportFailure.malformed,
        file: 'subscriptions.json',
      );
    });

    test('a list that is not a list', () async {
      await refused(
        zip(edited(files, 'stats.json', (d) => d['stats'] = 'none')),
        DataImportFailure.malformed,
        file: 'stats.json',
      );
    });

    test('a transcript whose file does not match its sha256', () async {
      final name = files.keys.firstWhere((n) => n.endsWith('.vtt'));
      await refused(
        zip({...files, name: utf8.encode(vtt('tampered'))}),
        DataImportFailure.checksumMismatch,
        file: name,
      );
    });

    test('an index entry whose file is not in the archive', () async {
      final name = files.keys.firstWhere((n) => n.endsWith('.vtt'));
      await refused(
        zip({...files}..remove(name)),
        DataImportFailure.malformed,
        file: 'transcripts/index.json',
      );
    });

    test(
      'a transcript index entry that does not match its file name',
      () async {
        await refused(
          zip(
            edited(files, 'transcripts/index.json', (d) {
              ((d['transcripts'] as List).first as Map)['guid'] = 'another';
            }),
          ),
          DataImportFailure.malformed,
          file: 'transcripts/index.json',
        );
      },
    );

    test('a transcript without any text', () async {
      final bytes = utf8.encode('WEBVTT\n');
      final name = files.keys.firstWhere((n) => n.endsWith('.vtt'));
      await refused(
        zip({
          ...edited(files, 'transcripts/index.json', (d) {
            final e = (d['transcripts'] as List).first as Map;
            e['sha256'] = transcriptSha256(bytes);
            e['size'] = bytes.length;
          }),
          name: bytes,
        }),
        DataImportFailure.malformed,
        file: 'transcripts/index.json',
      );
    });

    for (final name in [
      '../evil.txt',
      'transcripts/../../evil.vtt',
      '/etc/evil',
      r'..\evil.txt',
      'C:/evil.txt',
      'a/./b',
    ]) {
      test('path traversal: an entry named $name', () async {
        await refused(
          zip({...files, name: utf8.encode('x')}),
          DataImportFailure.unsafePath,
        );
      });
    }

    test('a symbolic link entry', () async {
      final archive = Archive();
      for (final e in files.entries) {
        archive.addFile(ArchiveFile.bytes(e.key, e.value));
      }
      archive.addFile(ArchiveFile.symlink('link', '/etc/passwd'));
      await refused(
        Uint8List.fromList(ZipEncoder().encode(archive)),
        DataImportFailure.unsafePath,
      );
    });

    test('oversized: too many entries, a too large entry, too many bytes '
        'in all, a too large file', () async {
      final entries = files.length;
      await refused(
        zip(files),
        DataImportFailure.tooLarge,
        with_: makeImporter(limits: DataImportLimits(entries: entries - 1)),
      );
      await refused(
        zip({...files, 'history.json': List.filled(2000, 0x20)}),
        DataImportFailure.tooLarge,
        with_: makeImporter(
          limits: const DataImportLimits(documentBytes: 1000),
        ),
      );
      final vttName = files.keys.firstWhere((n) => n.endsWith('.vtt'));
      await refused(
        zip(files),
        DataImportFailure.tooLarge,
        with_: makeImporter(
          limits: DataImportLimits(transcriptBytes: files[vttName]!.length - 1),
        ),
      );
      final total = files.values.fold<int>(0, (s, b) => s + b.length);
      await refused(
        zip(files),
        DataImportFailure.tooLarge,
        with_: makeImporter(limits: DataImportLimits(totalBytes: total - 1)),
      );
      final bytes = zip(files);
      await refused(
        bytes,
        DataImportFailure.tooLarge,
        with_: makeImporter(
          limits: DataImportLimits(archiveBytes: bytes.length - 1),
        ),
      );
    });

    /// Sets a 32-bit field of the local header (offset [local]) and the
    /// central header (offset [central]) of entry [name]; both must exist.
    Uint8List patched(
      Uint8List zip,
      String name,
      int local,
      int central,
      int value,
    ) {
      final out = Uint8List.fromList(zip);
      final bytes = utf8.encode(name);
      final view = ByteData.sublistView(out);
      var count = 0;
      for (var i = 0; i + 4 < out.length; i++) {
        final isLocal = view.getUint32(i, Endian.little) == 0x04034b50;
        final isCentral = view.getUint32(i, Endian.little) == 0x02014b50;
        if (!isLocal && !isCentral) continue;
        final nameAt = i + (isLocal ? 30 : 46);
        if (nameAt + bytes.length > out.length ||
            !listEquals(out.sublist(nameAt, nameAt + bytes.length), bytes)) {
          continue;
        }
        view.setUint32(i + (isLocal ? local : central), value, Endian.little);
        count++;
      }
      expect(count, 2);
      return out;
    }

    test('a refused merge does not initialize the device ID', () async {
      Future<bool> hasDeviceId() async =>
          (await dst.db.select(dst.db.settings).get()).any(
            (r) => r.key == AppDatabase.deviceIdKey,
          );
      expect(await hasDeviceId(), isFalse);
      await dst.db.customStatement(
        'CREATE TRIGGER fail_import BEFORE INSERT ON sync_outbox '
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      );
      await refused(zip(files), DataImportFailure.failed);
      expect(await hasDeviceId(), isFalse);
    });

    test('an entry the import does not read is still checked: a wrong CRC '
        'in subscriptions.opml, README.md or an unknown file', () async {
      for (final name in ['subscriptions.opml', 'README.md', 'extra.bin']) {
        final withExtra = zip({...files, 'extra.bin': utf8.encode('payload')});
        await refused(
          patched(withExtra, name, 14, 16, 0x12345678),
          DataImportFailure.unreadable,
        );
      }
    });

    test('an unclaimed directory under transcripts is refused; the plain '
        'transcripts/ directory entry is fine', () async {
      Uint8List withEntries(List<ArchiveFile> extra) {
        final archive = Archive();
        for (final e in files.entries) {
          archive.addFile(ArchiveFile.bytes(e.key, e.value));
        }
        extra.forEach(archive.addFile);
        return Uint8List.fromList(ZipEncoder().encode(archive));
      }

      for (final name in ['transcripts/orphan/', 'docs/', 'other/sub/']) {
        await refused(
          withEntries([ArchiveFile.directory(name)]),
          DataImportFailure.malformed,
          file: name,
        );
      }
      final summary = await importArchive(
        withEntries([ArchiveFile.directory('transcripts/')]),
      );
      expect(summary.added + summary.updated, greaterThan(0));
    });

    test('an unindexed payload in transcripts/ is refused', () async {
      final unindexed = 'transcripts/${'c' * 64}.vtt';
      await refused(
        zip({...files, unindexed: utf8.encode(vtt('smuggled'))}),
        DataImportFailure.malformed,
        file: unindexed,
      );
      await refused(
        zip({...files, 'transcripts/notes.txt': utf8.encode('x')}),
        DataImportFailure.malformed,
        file: 'transcripts/notes.txt',
      );
    });

    test('a marked item still needs a valid shape: the full validation '
        'runs before it is skipped', () async {
      const marker = 'redacted:00000000000000000000000000000001';
      Future<void> malformed(
        String file,
        String key,
        Map<String, Object?> item,
      ) => refused(
        zip(edited(files, file, (d) => (d[key] as List).add(item))),
        DataImportFailure.malformed,
        file: file,
      );
      // A marked bookmark without an id.
      await malformed('bookmarks.json', 'bookmarks', {
        'feedUrl': feed,
        'guid': marker,
        'positionMs': 1,
        'note': '',
        'createdAt': t0.toIso8601String(),
        'removed': false,
        'updatedAt': t2.toIso8601String(),
        'deviceId': 'dev-src',
      });
      // A marked history entry without its titles.
      await malformed('history.json', 'history', {
        'feedUrl': feed,
        'guid': marker,
        'listenedAt': t0.toIso8601String(),
        'removed': false,
        'updatedAt': t2.toIso8601String(),
        'deviceId': 'dev-src',
      });
      // A marked episode state of the wrong type.
      await malformed('episodes.json', 'episodes', {
        'feedUrl': feed,
        'guid': marker,
        'played': 'yes',
        'positionMs': 1,
        'updatedAt': t2.toIso8601String(),
        'deviceId': 'dev-src',
      });
      // A marked queue entry with no valid feed URL, and one with no position.
      await malformed('queue.json', 'items', {
        'feedUrl': 'not a URL',
        'guid': marker,
        'position': 9,
      });
      await malformed('queue.json', 'items', {'feedUrl': feed, 'guid': marker});
      // A marked transcript entry without its metadata.
      final name = files.keys.firstWhere((n) => n.endsWith('.vtt'));
      final entry =
          ((jsonDecode(utf8.decode(files['transcripts/index.json']!))
                          as Map)['transcripts']
                      as List)
                  .first
              as Map<String, Object?>;
      final markedId = generatedTranscriptId(feedUri, marker);
      await refused(
        zip({
          ...edited(files, 'transcripts/index.json', (d) {
            (d['transcripts'] as List).add(
              {...entry, 'file': 'transcripts/$markedId.vtt', 'guid': marker}
                ..remove('language'),
            );
          }),
          'transcripts/$markedId.vtt': files[name]!,
        }),
        DataImportFailure.malformed,
        file: 'transcripts/index.json',
      );
    });

    test('rejects a malformed addedAt on a marked queue entry, and one that '
        'is missing', () async {
      for (final addedAt in <Object?>['yesterday', 5, null]) {
        await refused(
          zip(
            edited(files, 'queue.json', (d) {
              (d['items'] as List).add({
                'feedUrl': feed,
                'guid': 'redacted:00000000000000000000000000000003',
                'position': 9,
                'addedAt': ?addedAt,
              });
            }),
          ),
          DataImportFailure.malformed,
          file: 'queue.json',
        );
      }
      // An entry that is not a map is no entry.
      await refused(
        zip(edited(files, 'queue.json', (d) => (d['items'] as List).add(7))),
        DataImportFailure.malformed,
        file: 'queue.json',
      );
    });

    test('counts a marked entry even when the queue has no stamp', () async {
      final before = (await library(dst.db))['queue.json'];
      final summary = await importArchive(
        zip(
          edited(files, 'queue.json', (d) {
            d['updatedAt'] = null;
            d['deviceId'] = null;
            (d['items'] as List).add({
              'feedUrl': feed,
              'guid': 'redacted:00000000000000000000000000000002',
              'position': 5,
              'addedAt': t0.toIso8601String(),
            });
          }),
        ),
      );
      // Not merged, so the whole queue (the file's entry and the marked one)
      // is counted.
      expect(summary.counts[DataImportType.queue]!.notImportable, 2);
      expect((await library(dst.db))['queue.json'], before);
    });

    test(
      'a malformed queue.json is refused whole, never half-merged',
      () async {
        await refused(
          zip(
            edited(files, 'queue.json', (d) {
              d['updatedAt'] = null;
              d['items'] = 'not a list';
            }),
          ),
          DataImportFailure.malformed,
          file: 'queue.json',
        );
        await refused(
          zip(
            edited(files, 'queue.json', (d) {
              d['items'] = null;
            }),
          ),
          DataImportFailure.malformed,
          file: 'queue.json',
        );
        for (final bad in [
          {'feedUrl': 'not a URL', 'guid': 'g', 'position': 0},
          {'feedUrl': 'ftp://a.example.com/f', 'guid': 'g', 'position': 0},
          {
            'feedUrl': 'https://u:p@a.example.com/f',
            'guid': 'g',
            'position': 0,
          },
          {'feedUrl': feed, 'guid': '', 'position': 0},
        ]) {
          await refused(
            zip(
              edited(files, 'queue.json', (d) {
                (d['items'] as List).add(bad);
              }),
            ),
            DataImportFailure.malformed,
            file: 'queue.json',
          );
        }
        // The same entry twice would be dropped by the merge.
        await refused(
          zip(
            edited(files, 'queue.json', (d) {
              (d['items'] as List).add({
                'feedUrl': feed,
                'guid': 'ep-3',
                'position': 1,
              });
            }),
          ),
          DataImportFailure.malformed,
          file: 'queue.json',
        );
      },
    );

    test('data that inflates past the size its headers declare', () async {
      // A valid history.json padded to 300 KB (it compresses to almost
      // nothing), then both headers (local and central) made to say 100 bytes.
      final doc = jsonDecode(
        utf8.decode(files['history.json']!),
      ) as Map<String, Object?>;
      final padded = utf8.encode('${jsonEncode(doc)}${' ' * 300000}');
      final honest = zip({...files, 'history.json': padded});
      final lying = patched(honest, 'history.json', 22, 24, 100);
      await refused(lying, DataImportFailure.tooLarge);
    });

    test(
      'a ZIP that makes the guard count the total, not only each entry',
      () async {
        // Honest sizes, but the sum is over the limit: refused before any
        // entry is inflated.
        final total = files.values.fold<int>(0, (s, b) => s + b.length);
        await refused(
          zip(files),
          DataImportFailure.tooLarge,
          with_: makeImporter(limits: DataImportLimits(totalBytes: total ~/ 2)),
        );
      },
    );

    test('a database failure while merging rolls everything back', () async {
      // The merge itself fails on its last statement; no row of the archive
      // may remain.
      await dst.db.customStatement(
        'CREATE TRIGGER fail_import BEFORE INSERT ON sync_outbox '
        "WHEN NEW.kind = 'generated_transcript' "
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      );
      await refused(zip(files), DataImportFailure.failed);
    });
  });

  // The episode order of a podcast is its own item (`episodeSorts`), with its
  // own stamp. Adapted from the verifier's probe: the order lives in
  // `podcast_episode_sorts`, an archive from before D45 has no `episodeSorts`,
  // and the clearing archive carries an explicit null.
  for (final omit in [true, false]) {
    test(
      omit
          ? 'legacy archive preserves an unrepresented sort'
          : 'archive explicit null clears the sort',
      () async {
        await seed(dst.db, at: t1, device: 'local', v: 1);
        await dst.db
            .into(dst.db.podcastEpisodeSorts)
            .insert(
              PodcastEpisodeSortsCompanion.insert(
                feedUrl: feed,
                sort: const Value('longest'),
                updatedAt: t1,
                deviceId: 'local',
              ),
            );
        await seed(srcDb, at: t2, device: 'legacy', v: 2);
        if (!omit) {
          await srcDb
              .into(srcDb.podcastEpisodeSorts)
              .insert(
                PodcastEpisodeSortsCompanion.insert(
                  feedUrl: feed,
                  updatedAt: t2,
                  deviceId: 'legacy',
                ),
              );
        }
        final files = unzip(await export(srcDb, srcStore));
        if (!omit) {
          final before = await raw(dst.db);
          final malformed = edited(files, 'settings.json', (doc) {
            ((doc['episodeSorts'] as List).single as Map).remove('sort');
          });
          await expectLater(
            importArchive(zip(malformed)),
            throwsA(
              isA<DataImportException>().having(
                (e) => e.failure,
                'failure',
                DataImportFailure.malformed,
              ),
            ),
          );
          expect(await raw(dst.db), before);
        }
        await importArchive(
          zip(
            edited(files, 'settings.json', (doc) {
              if (omit) doc.remove('episodeSorts');
            }),
          ),
        );
        final settings = await (dst.db.select(
          dst.db.podcastPlaybackSettings,
        )..where((r) => r.feedUrl.equals(feed))).getSingle();
        expect(settings.updatedAt, t2, reason: 'the other fields still merge');
        final row = await (dst.db.select(
          dst.db.podcastEpisodeSorts,
        )..where((r) => r.feedUrl.equals(feed))).getSingle();
        expect(row.sort, omit ? 'longest' : null);
        expect(row.updatedAt, omit ? t1 : t2);
      },
    );
  }

  test('an archive carries the episode orders and an import merges them by '
      'their own stamp', () async {
    await seed(dst.db, at: t1, device: 'local', v: 1);
    await dst.db
        .into(dst.db.podcastEpisodeSorts)
        .insert(
          PodcastEpisodeSortsCompanion.insert(
            feedUrl: feed,
            sort: const Value('shortest'),
            updatedAt: t2.add(const Duration(hours: 1)),
            deviceId: 'local',
          ),
        );
    await seed(srcDb, at: t2, device: 'src', v: 2);
    for (final (url, sort) in [(feed, 'oldest'), (feed2, 'longest')]) {
      await srcDb
          .into(srcDb.podcastEpisodeSorts)
          .insert(
            PodcastEpisodeSortsCompanion.insert(
              feedUrl: url,
              sort: Value(sort),
              updatedAt: t2,
              deviceId: 'src',
            ),
          );
    }
    final files = unzip(await export(srcDb, srcStore));
    final doc = jsonDecode(
      utf8.decode(files['settings.json']!),
    ) as Map<String, Object?>;
    expect((doc['episodeSorts']! as List).length, 2);
    await importArchive(zip(files));
    final rows = {
      for (final r in await dst.db.select(dst.db.podcastEpisodeSorts).get())
        r.feedUrl: r.sort,
    };
    expect(rows, {feed: 'shortest', feed2: 'longest'});
  });
}
