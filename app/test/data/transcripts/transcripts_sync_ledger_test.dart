import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_generated_transcripts.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_transcript_index.dart';

/// What a device records for sync when the app saves or deletes a generated
/// transcript (D35): one row per episode in `generated_transcripts`, stamped
/// and queued, and what the start-up backfill does for transcripts kept before
/// the table existed.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final feed = Uri.parse('https://feed.example.com/rss');
  Episode episode(String guid) => Episode(
    guid: guid,
    title: 'Episode',
    enclosure: Enclosure(url: Uri.parse('https://cdn.example.net/$guid.mp3')),
  );
  final segments = [
    TranscriptSegment(
      start: Duration.zero,
      end: const Duration(seconds: 2),
      text: 'Bienvenidos al programa de hoy.',
    ),
  ];

  late Directory dir;
  late AppDatabase db;
  late DriftGeneratedTranscripts ledger;
  late GeneratedTranscriptStore store;
  late TranscriptsService service;
  var now = DateTime.utc(2026, 5, 1, 8);

  TranscriptsService build({
    bool withLedger = true,
    FakeTranscriptIndex? index,
  }) => TranscriptsService(
    http: CompanionHttp(
      client: MockClient.streaming(
        (request, _) async => http.StreamedResponse(const Stream.empty(), 404),
      ),
      userAgent: 'test',
    ),
    store: FakeDownloadManager(),
    credentials: FakeCredentialStore(),
    deviceLanguage: () => 'en',
    index: index ?? FakeTranscriptIndex(),
    generated: store,
    ledger: withLedger ? ledger : null,
  );

  Future<List<GeneratedTranscriptRow>> rows() =>
      db.select(db.generatedTranscripts).get();
  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };
  String idOf(String guid) => generatedTranscriptId(feed, guid);

  setUp(() async {
    now = DateTime.utc(2026, 5, 1, 8);
    dir = await Directory.systemTemp.createTemp('transcript_ledger');
    db = AppDatabase(NativeDatabase.memory());
    ledger = DriftGeneratedTranscripts(db, clock: () => now);
    store = GeneratedTranscriptStore(
      directory: () async => Directory('${dir.path}/generated_transcripts'),
    );
    service = build();
  });
  tearDown(() async {
    await service.idle;
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'saving a generated transcript records a live row: id, hash, size, '
    'language, model, stamp, origin this device, held here; queued',
    () async {
      expect(
        await service.saveGenerated(
          feed,
          episode('g1'),
          segments,
          language: 'es',
          model: 'standard',
        ),
        isTrue,
      );
      final stored = (await rows()).single;
      final bytes = (await store.read(feed, 'g1'))!;
      final deviceId = await db.deviceId();
      expect(stored.id, idOf('g1'));
      expect(stored.feedUrl, feed.toString());
      expect(stored.guid, 'g1');
      expect(stored.language, 'es');
      expect(stored.model, 'standard');
      expect(stored.size, bytes.length);
      expect(stored.sha256, transcriptSha256(bytes));
      expect(stored.removed, isFalse);
      expect(stored.deviceId, deviceId);
      expect(stored.originDeviceId, deviceId);
      expect(stored.downloaded, isTrue);
      expect(stored.updatedAt, now);
      expect(await outbox(), {(SyncKind.generatedTranscript, idOf('g1'))});
      final info = (await ledger.info(feed, 'g1'))!;
      expect(info.fromOtherDevice, isFalse);
    },
  );

  test('a save that fails records nothing', () async {
    expect(await service.saveGenerated(feed, episode('g1'), const []), isFalse);
    expect(await rows(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('regenerating replaces the hash with a newer stamp', () async {
    await service.saveGenerated(feed, episode('g1'), segments);
    final first = (await rows()).single;
    now = now.add(const Duration(minutes: 1));
    await service.saveGenerated(feed, episode('g1'), [
      TranscriptSegment(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        text: 'Otro texto.',
      ),
    ]);
    final second = (await rows()).single;
    expect(second.sha256, isNot(first.sha256));
    expect(second.updatedAt.isAfter(first.updatedAt), isTrue);
  });

  test('deleting one tombstones it (newer stamp, queued) and keeps its '
      'values', () async {
    await service.saveGenerated(feed, episode('g1'), segments);
    final live = (await rows()).single;
    await db.delete(db.syncOutbox).go();
    now = now.add(const Duration(minutes: 1));
    await service.deleteGenerated(feed, episode('g1'));
    final gone = (await rows()).single;
    expect(gone.removed, isTrue);
    expect(gone.updatedAt.isAfter(live.updatedAt), isTrue);
    expect(gone.sha256, live.sha256);
    expect(gone.size, live.size);
    expect(await store.read(feed, 'g1'), isNull);
    expect(await outbox(), {(SyncKind.generatedTranscript, idOf('g1'))});
    expect(await ledger.info(feed, 'g1'), isNull);
  });

  test('regenerating a deleted transcript makes its row live again', () async {
    await service.saveGenerated(feed, episode('g1'), segments);
    now = now.add(const Duration(minutes: 1));
    await service.deleteGenerated(feed, episode('g1'));
    await db.delete(db.syncOutbox).go();
    now = now.add(const Duration(minutes: 1));
    await service.saveGenerated(feed, episode('g1'), [
      TranscriptSegment(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        text: 'Otro texto.',
      ),
    ]);
    final row = (await rows()).single;
    expect(row.removed, isFalse);
    expect(row.updatedAt, now);
    expect(row.size, (await store.read(feed, 'g1'))!.length);
    expect(await outbox(), {(SyncKind.generatedTranscript, idOf('g1'))});
    expect(await ledger.info(feed, 'g1'), isNotNull);
  });

  test(
    'delete all does not tombstone an episode saved again meanwhile',
    () async {
      await service.saveGenerated(feed, episode('g1'), segments);
      await service.saveGenerated(feed, episode('g2'), segments);
      final paused = _PausingIndex();
      service = build(index: paused);
      final bulk = service.deleteAllGenerated();
      final held = await paused.reached.future;
      // The first one is done (its section is free); the bulk delete is
      // inside the section of [held].
      final other = paused.first!;
      now = now.add(const Duration(minutes: 1));
      await service.saveGenerated(feed, episode(other), segments);
      paused.release.complete();
      await bulk;
      final byId = {for (final r in await rows()) r.id: r};
      expect(byId[idOf(other)]!.removed, isFalse);
      expect(byId[idOf(held)]!.removed, isTrue);
    },
  );

  test('delete all tombstones every transcript', () async {
    await service.saveGenerated(feed, episode('g1'), segments);
    await service.saveGenerated(feed, episode('g2'), segments);
    await db.delete(db.syncOutbox).go();
    now = now.add(const Duration(minutes: 1));
    await service.deleteAllGenerated();
    expect([for (final r in await rows()) r.removed], [true, true]);
    expect(await outbox(), {
      (SyncKind.generatedTranscript, idOf('g1')),
      (SyncKind.generatedTranscript, idOf('g2')),
    });
    expect(await store.list(), isEmpty);
  });

  test('the files of a pulled transcript are kept without recording '
      'anything (the metadata came from the server)', () async {
    final vtt = Uint8List.fromList(
      utf8.encode('WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nHola\n'),
    );
    expect(await service.write(feed, 'g9', vtt, language: 'es'), isTrue);
    expect(await store.read(feed, 'g9'), vtt);
    expect(await service.read(feed, 'g9'), vtt);
    await service.delete(feed, 'g9');
    expect(await store.read(feed, 'g9'), isNull);
    expect(await rows(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('a pulled file with no text or over the cap is refused', () async {
    expect(await service.write(feed, 'g9', Uint8List(0)), isFalse);
    expect(
      await service.write(
        feed,
        'g9',
        Uint8List.fromList(utf8.encode('WEBVTT\n')),
      ),
      isFalse,
    );
    expect(
      await service.write(feed, 'g9', Uint8List(transcriptMaxBytes + 1)),
      isFalse,
    );
    expect(await store.read(feed, 'g9'), isNull);
  });

  test(
    'without a ledger nothing is recorded and everything else works',
    () async {
      service = build(withLedger: false);
      expect(
        await service.saveGenerated(feed, episode('g1'), segments),
        isTrue,
      );
      await service.deleteGenerated(feed, episode('g1'));
      expect(await rows(), isEmpty);
    },
  );

  test('start-up backfill: a transcript kept before v18 gets a row once, '
      'queued, with its creation time; the files are read only then', () async {
    // Kept by an earlier build: no ledger.
    final old = build(withLedger: false);
    await old.saveGenerated(
      feed,
      episode('g1'),
      segments,
      language: 'ca',
      model: 'base',
    );
    expect(await rows(), isEmpty);
    final created = (await store.list()).single.created;

    now = DateTime.utc(2026, 6, 1);
    await service.syncGenerated();

    final stored = (await rows()).single;
    final bytes = (await store.read(feed, 'g1'))!;
    expect(stored.id, idOf('g1'));
    expect(stored.language, 'ca');
    expect(stored.model, 'base');
    expect(stored.sha256, transcriptSha256(bytes));
    expect(stored.size, bytes.length);
    expect(stored.createdAt, created);
    expect(stored.updatedAt, now);
    expect(stored.downloaded, isTrue);
    expect(stored.removed, isFalse);
    expect(await outbox(), {(SyncKind.generatedTranscript, idOf('g1'))});

    // A second start-up changes nothing.
    await db.delete(db.syncOutbox).go();
    now = now.add(const Duration(days: 1));
    await service.syncGenerated();
    expect((await rows()).single.updatedAt, stored.updatedAt);
    expect(await outbox(), isEmpty);
  });

  test(
    'the backfill does not bring back a transcript that has a tombstone',
    () async {
      await service.saveGenerated(feed, episode('g1'), segments);
      await ledger.recordDeleted(feed, 'g1');
      // The file is still there (its deletion failed): the tombstone stands.
      expect((await rows()).single.removed, isTrue);
      await db.delete(db.syncOutbox).go();
      await service.syncGenerated();
      expect((await rows()).single.removed, isTrue);
      expect(await outbox(), isEmpty);
    },
  );

  test('the quota state is a device setting, not a synced one', () async {
    expect(
      LocalSettings.generatedTranscriptsQuotaFull,
      isNot(isIn(SyncedSettings.keys)),
    );
    expect(await ledger.watchQuotaFull().first, isFalse);
    await db.setTranscriptQuotaFull();
    expect(await ledger.watchQuotaFull().first, isTrue);
    await db.clearTranscriptQuotaFull();
    expect(await ledger.watchQuotaFull().first, isFalse);
  });
}

/// Holds the second index removal of a bulk delete (inside that guid's
/// section) until [release]; [reached] completes with its guid and [first]
/// is the guid of the first removal, already finished.
class _PausingIndex extends FakeTranscriptIndex {
  final reached = Completer<String>();
  final release = Completer<void>();
  String? first;

  @override
  Future<void> removeGenerated(Uri feedUrl, String guid) async {
    if (first == null) {
      first = guid;
    } else if (!reached.isCompleted) {
      reached.complete(guid);
      await release.future;
    }
    await super.removeGenerated(feedUrl, guid);
  }
}
