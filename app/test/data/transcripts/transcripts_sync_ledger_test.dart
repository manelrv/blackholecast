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
import 'package:flutter/foundation.dart' show debugPrint;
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
    GeneratedTranscriptLedger? using,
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
    ledger: withLedger ? (using ?? ledger) : null,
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

  group('the ledger is written inside the episode section', () {
    test(
      'a delete that arrives between a first save\'s file write and its '
      'record runs after the record: no live row for a missing file',
      () async {
        final gated = _GatedLedger(ledger)..holdSaved = Completer<void>();
        service = build(using: gated);
        final save = service.saveGenerated(feed, episode('g1'), segments);
        await gated.savedReached.future;
        // The file is written; the record is held.
        final delete = service.deleteGenerated(feed, episode('g1'));
        // Real file I/O: give the other call time to get as far as it can.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        gated.holdSaved!.complete();
        expect(await save, isTrue);
        await delete;

        expect(await store.read(feed, 'g1'), isNull);
        final stored = (await rows()).single;
        expect(stored.removed, isTrue, reason: 'tombstoned, never live');
      },
    );

    test('a save that arrives while a delete is between its file removal and '
        'its tombstone runs after it: the new transcript stays live', () async {
      await service.saveGenerated(feed, episode('g1'), segments);
      final gated = _GatedLedger(ledger)..holdDeleted = Completer<void>();
      service = build(using: gated);
      final delete = service.deleteGenerated(feed, episode('g1'));
      await gated.deletedReached.future;
      final save = service.saveGenerated(feed, episode('g1'), [
        TranscriptSegment(
          start: Duration.zero,
          end: const Duration(seconds: 1),
          text: 'Texto nuevo.',
        ),
      ]);
      // Real file I/O: give the other call time to get as far as it can.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      gated.holdDeleted!.complete();
      await delete;
      expect(await save, isTrue);

      final bytes = (await store.read(feed, 'g1'))!;
      expect(utf8.decode(bytes), contains('Texto nuevo.'));
      final stored = (await rows()).single;
      expect(stored.removed, isFalse);
      expect(stored.sha256, transcriptSha256(bytes));
    });
  });

  group('ledger failures', () {
    late List<String> logs;
    setUp(() {
      logs = [];
      final previous = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) =>
          logs.add(message ?? '');
      addTearDown(() => debugPrint = previous);
    });

    test('a save whose ledger write throws is kept and indexed, and the '
        'failure is logged without paths', () async {
      final index = FakeTranscriptIndex();
      final gated = _GatedLedger(ledger)..failSaved = true;
      service = build(using: gated, index: index);
      expect(
        await service.saveGenerated(feed, episode('g1'), segments),
        isTrue,
      );
      expect(await store.read(feed, 'g1'), isNotNull);
      expect(index.texts(feed, 'g1'), isNotNull, reason: 'still indexed');
      expect(await rows(), isEmpty);
      final line = logs.singleWhere((l) => l.contains('ledger'));
      expect(line, contains('StateError'));
      expect(line, isNot(contains(dir.path)));
      expect(line, isNot(contains('feed.example.com')));
    });

    test('a delete whose tombstone fails removes the file and the index rows, '
        'logs, and throws to the caller', () async {
      final index = FakeTranscriptIndex();
      service = build(index: index);
      await service.saveGenerated(feed, episode('g1'), segments);
      final gated = _GatedLedger(ledger)..failDeleted = true;
      service = build(using: gated, index: index);
      await expectLater(
        service.deleteGenerated(feed, episode('g1')),
        throwsA(isA<StateError>()),
      );
      expect(await store.read(feed, 'g1'), isNull);
      expect(index.texts(feed, 'g1'), isNull);
      expect((await rows()).single.removed, isFalse, reason: 'not synced');
      final line = logs.singleWhere((l) => l.contains('ledger'));
      expect(line, contains('StateError'));
      expect(line, isNot(contains(dir.path)));
    });

    test('the lock is released after a failed tombstone: the next save '
        'works', () async {
      await service.saveGenerated(feed, episode('g1'), segments);
      final gated = _GatedLedger(ledger)..failDeleted = true;
      service = build(using: gated);
      await expectLater(
        service.deleteGenerated(feed, episode('g1')),
        throwsA(isA<StateError>()),
      );
      expect(
        await service.saveGenerated(feed, episode('g1'), segments),
        isTrue,
      );
    });

    test('delete all with a failing tombstone: every file goes, the other '
        'episodes are still handled, and it throws', () async {
      final index = FakeTranscriptIndex();
      service = build(index: index);
      await service.saveGenerated(feed, episode('g1'), segments);
      await service.saveGenerated(feed, episode('g2'), segments);
      final gated = _GatedLedger(ledger)..failDeleted = true;
      service = build(using: gated, index: index);
      await expectLater(
        service.deleteAllGenerated(),
        throwsA(isA<StateError>()),
      );
      expect(await store.read(feed, 'g1'), isNull);
      expect(await store.read(feed, 'g2'), isNull);
      expect(index.texts(feed, 'g1'), isNull);
      expect(index.texts(feed, 'g2'), isNull);
    });

    test('a delete with a healthy ledger still completes and tombstones '
        '(preserved)', () async {
      await service.saveGenerated(feed, episode('g1'), segments);
      await service.deleteGenerated(feed, episode('g1'));
      expect((await rows()).single.removed, isTrue);
    });
  });

  group('writeDownloaded', () {
    Uint8List vtt(String text) => Uint8List.fromList(
      utf8.encode('WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n$text\n'),
    );

    test('keeps the bytes when the row still expects them', () async {
      expect(
        await service.writeDownloaded(
          feed,
          'g1',
          vtt('bajado'),
          stillExpected: () async => true,
        ),
        isTrue,
      );
      expect(utf8.decode((await store.read(feed, 'g1'))!), contains('bajado'));
    });

    test('keeps nothing when the row no longer expects them', () async {
      expect(
        await service.writeDownloaded(
          feed,
          'g1',
          vtt('bajado'),
          stillExpected: () async => false,
        ),
        isFalse,
      );
      expect(await store.read(feed, 'g1'), isNull);
    });

    test('asks inside the episode section: a save queued meanwhile waits, '
        'then replaces it', () async {
      final gate = Completer<void>();
      final reached = Completer<void>();
      final download = service.writeDownloaded(
        feed,
        'g1',
        vtt('bajado'),
        stillExpected: () async {
          reached.complete();
          await gate.future;
          return true;
        },
      );
      await reached.future;
      final save = service.saveGenerated(feed, episode('g1'), segments);
      await Future<void>.delayed(Duration.zero);
      expect(await store.read(feed, 'g1'), isNull, reason: 'save waits');
      gate.complete();
      expect(await download, isTrue);
      expect(await save, isTrue);
      expect(
        utf8.decode((await store.read(feed, 'g1'))!),
        contains('Bienvenidos'),
      );
    });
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

/// The real ledger, holding `recordSaved` / `recordDeleted` until released.
class _GatedLedger implements GeneratedTranscriptLedger {
  _GatedLedger(this._inner);

  final GeneratedTranscriptLedger _inner;
  Completer<void>? holdSaved;
  Completer<void>? holdDeleted;

  /// Makes `recordSaved` / `recordDeleted` throw (the ledger is down).
  var failSaved = false;
  var failDeleted = false;
  final savedReached = Completer<void>();
  final deletedReached = Completer<void>();

  @override
  Future<void> recordSaved(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
  }) async {
    if (failSaved) throw StateError('ledger down');
    if (holdSaved case final hold?) {
      savedReached.complete();
      await hold.future;
    }
    await _inner.recordSaved(
      feedUrl,
      guid,
      vtt,
      language: language,
      model: model,
    );
  }

  @override
  Future<void> recordDeleted(Uri feedUrl, String guid) async {
    if (failDeleted) throw StateError('ledger down');
    if (holdDeleted case final hold?) {
      deletedReached.complete();
      await hold.future;
    }
    await _inner.recordDeleted(feedUrl, guid);
  }

  @override
  Future<void> recordAllDeleted(List<(Uri, String)> episodes) =>
      _inner.recordAllDeleted(episodes);

  @override
  Future<Set<String>> recordedIds() => _inner.recordedIds();

  @override
  Future<void> recordExisting(
    Uri feedUrl,
    String guid,
    Uint8List vtt, {
    String? language,
    String? model,
    DateTime? created,
  }) => _inner.recordExisting(
    feedUrl,
    guid,
    vtt,
    language: language,
    model: model,
    created: created,
  );
}
