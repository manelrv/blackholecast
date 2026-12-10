import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_generated_transcripts.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/sync.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `generated_transcript` kind (D35, S9 of `odd/tasks/auto-transcription.md`):
/// the blob goes up before the metadata, a pulled item is fetched lazily and
/// verified, deletes are tombstones, the quota pauses uploads.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  final feed = Uri.parse('https://a.example.com/feed');

  String vtt(String text) => 'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n$text\n';
  String id(String guid) => generatedTranscriptId(feed, guid);

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  Future<GeneratedTranscriptRow> row(SyncDevice d, String guid) => (d.db.select(
    d.db.generatedTranscripts,
  )..where((t) => t.id.equals(id(guid)))).getSingle();

  group('the id', () {
    test('is the SHA-256 of the normalized feed URL, a line feed and the GUID, '
        'as the server documents it', () {
      // sha256("https://a.example.com/feed\nep-1"), computed outside the app.
      const expected =
          '3b7cdc89429dbf428d337e54f60a6b220dfaebb646757f8e6306a735f52b47f1';
      expect(generatedTranscriptId(feed, 'ep-1'), expected);
      // Normalization: case of the host, default port, fragment, userinfo.
      expect(
        generatedTranscriptId(
          Uri.parse('HTTPS://A.Example.com:443/feed#frag'),
          'ep-1',
        ),
        expected,
      );
      expect(generatedTranscriptId(feed, 'ep-2'), isNot(expected));
      expect(expected, matches(RegExp(r'^[0-9a-f]{64}$')));
    });
  });

  group('upload', () {
    test('the blob goes first (gzip, hash of the raw text), then the metadata '
        'through the outbox', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-1'))});
      await a.sync();

      // A pull first (what the server holds), then the blob, then the item.
      expect(server.events, ['sync', 'put:${id('ep-1')}', 'sync']);
      expect(
        (server.requests.first['changes'] as Map?)?['generated_transcript'],
        isNull,
      );
      expect(
        (server.requests.last['changes']! as Map)['generated_transcript'],
        hasLength(1),
      );
      expect(utf8.decode(server.blob('u1', id('ep-1'))!), vtt('hola'));
      final item = server.generatedTranscript('u1', id('ep-1'))!;
      expect(item['feed_url'], feed.toString());
      expect(item['guid'], 'ep-1');
      expect(item['language'], 'es');
      expect(item['model'], 'standard');
      expect(item['size'], utf8.encode(vtt('hola')).length);
      expect(item['sha256'], transcriptSha256(utf8.encode(vtt('hola'))));
      expect(item['removed'], isFalse);
      expect(item['updated_at'], ms(a.now));
      expect(item['device_id'], await a.db.deviceId());
      expect(await a.outbox(), isEmpty);
    });

    test(
      'a transient failure keeps the item queued, never sends its '
      'metadata, lets the other kinds sync, and the next run uploads',
      () async {
        await a.generate(feed, 'ep-1', vtt('hola'));
        final bookmark = await a.bookmarks.add(
          feedUrl: feed.toString(),
          guid: 'ep-1',
          positionMs: 5,
        );
        server.putFailures.add(const SyncException(SyncFailureKind.network));

        await expectLater(
          a.sync(),
          throwsA(
            isA<SyncException>().having(
              (e) => e.kind,
              'kind',
              SyncFailureKind.network,
            ),
          ),
        );
        expect(server.generatedTranscript('u1', id('ep-1')), isNull);
        expect(server.bookmark('u1', bookmark.id), isNotNull);
        expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-1'))});

        await a.sync();
        expect(server.blob('u1', id('ep-1')), isNotNull);
        expect(server.generatedTranscript('u1', id('ep-1')), isNotNull);
        expect(await a.outbox(), isEmpty);
      },
    );

    test('an unauthorized upload stops the run like any 401', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      server.putFailures.add(const SyncException(SyncFailureKind.unauthorized));
      await expectLater(
        a.sync(),
        throwsA(
          isA<SyncException>().having(
            (e) => e.kind,
            'kind',
            SyncFailureKind.unauthorized,
          ),
        ),
      );
      expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-1'))});
    });

    test('a server without blob storage waits quietly: the run succeeds and '
        'the item stays queued', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      server.putFailures.add(const SyncException(SyncFailureKind.unavailable));
      await a.sync();
      expect(server.generatedTranscript('u1', id('ep-1')), isNull);
      expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-1'))});
    });

    test('413 quota_exceeded sets the device-local quota state, uploads stop, '
        'and the others still sync', () async {
      server.quotaCount = 1;
      await a.generate(feed, 'ep-1', vtt('uno'));
      a.now = a.now.add(const Duration(seconds: 1));
      await a.generate(feed, 'ep-2', vtt('dos'));
      expect(await a.transcripts.watchQuotaFull().first, isFalse);

      await a.sync();

      expect(await a.transcripts.watchQuotaFull().first, isTrue);
      expect(server.blob('u1', id('ep-1')), isNotNull);
      expect(server.blob('u1', id('ep-2')), isNull);
      expect(server.generatedTranscript('u1', id('ep-1')), isNotNull);
      expect(
        server.generatedTranscript('u1', id('ep-2')),
        isNull,
        reason: 'metadata never goes without its blob',
      );
      expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-2'))});
      // The local transcript stays.
      expect(a.files.text(feed, 'ep-2'), vtt('dos'));

      // Still full: no upload is tried at all.
      server.events.clear();
      await a.sync();
      expect(server.events.where((e) => e.startsWith('put:')), isEmpty);
      expect(await a.transcripts.watchQuotaFull().first, isTrue);
    });

    test('a deletion that reaches the server makes room: the state clears and '
        'the waiting transcript uploads in the same run', () async {
      server.quotaCount = 1;
      await a.generate(feed, 'ep-1', vtt('uno'));
      a.now = a.now.add(const Duration(seconds: 1));
      await a.generate(feed, 'ep-2', vtt('dos'));
      await a.sync();
      expect(await a.transcripts.watchQuotaFull().first, isTrue);

      a.now = a.now.add(const Duration(seconds: 1));
      await a.deleteGenerated(feed, 'ep-1');
      await a.sync();

      expect(await a.transcripts.watchQuotaFull().first, isFalse);
      expect(server.blob('u1', id('ep-1')), isNull);
      expect(utf8.decode(server.blob('u1', id('ep-2'))!), vtt('dos'));
      expect(server.generatedTranscript('u1', id('ep-2')), isNotNull);
      expect(await a.outbox(), isEmpty);
    });

    test('413 payload_too_large skips that transcript only: it stays local, '
        'nothing is sent for it, no quota state, the others upload', () async {
      server.maxBlobBytes = 120;
      final big = vtt(
        [for (var i = 0; i < 600; i++) 'línea $i ${i * 7919 % 1009}']
            .join('\n'),
      );
      await a.generate(feed, 'ep-big', big);
      a.now = a.now.add(const Duration(seconds: 1));
      await a.generate(feed, 'ep-ok', vtt('ok'));

      await a.sync();

      expect(server.generatedTranscript('u1', id('ep-big')), isNull);
      expect(server.blob('u1', id('ep-big')), isNull);
      expect(server.generatedTranscript('u1', id('ep-ok')), isNotNull);
      expect(a.files.text(feed, 'ep-big'), big);
      expect((await row(a, 'ep-big')).removed, isFalse);
      expect(await a.outbox(), isEmpty);
      expect(await a.transcripts.watchQuotaFull().first, isFalse);
    });

    test('a file that changed or vanished since it was recorded is dropped '
        'from the outbox, not sent', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      await a.generate(feed, 'ep-2', vtt('adios'));
      a.files.kept[id('ep-1')] = Uint8List.fromList(utf8.encode(vtt('otro')));
      a.files.kept.remove(id('ep-2'));
      await a.sync();
      expect(server.events.where((e) => e.startsWith('put:')), isEmpty);
      expect(server.generatedTranscript('u1', id('ep-1')), isNull);
      expect(server.generatedTranscript('u1', id('ep-2')), isNull);
      expect(await a.outbox(), isEmpty);
    });

    test(
      'language and model are sent the way the server accepts them',
      () async {
        await a.generate(
          feed,
          'ep-1',
          vtt('hola'),
          language: 'es-ES-with-a-very-long-tag',
          model: 'mo\u0007del',
        );
        await a.sync();
        final item = server.generatedTranscript('u1', id('ep-1'))!;
        expect(item['language'], 'es-ES-with-a-ver');
        expect(item['model'], 'model');
      },
    );
  });

  group('signed out', () {
    test('nothing is sent, the transcript is recorded locally, and signing in '
        'uploads it', () async {
      final signedOut = a.engineWith(
        credentials: () async =>
            throw const AccountException(AccountFailureKind.notSignedIn),
      );
      await a.generate(feed, 'ep-1', vtt('hola'));
      await expectLater(
        signedOut.run(),
        throwsA(
          isA<SyncException>().having(
            (e) => e.kind,
            'kind',
            SyncFailureKind.notSignedIn,
          ),
        ),
      );
      expect(server.events, isEmpty);
      expect(a.files.text(feed, 'ep-1'), vtt('hola'));
      expect((await row(a, 'ep-1')).downloaded, isTrue);

      // Signing out clears the outbox; signing in again queues the snapshot.
      await a.engine.reset();
      expect(await a.outbox(), isEmpty);
      await a.sync();
      expect(server.events, ['sync', 'put:${id('ep-1')}', 'sync']);
      expect(server.generatedTranscript('u1', id('ep-1')), isNotNull);
    });

    test(
      'the quota state belongs to the account: sign-out clears it',
      () async {
        await a.db.setTranscriptQuotaFull();
        expect(await a.transcripts.watchQuotaFull().first, isTrue);
        await a.engine.reset();
        expect(await a.transcripts.watchQuotaFull().first, isFalse);
      },
    );
  });

  group('platform of the device that generated it (D35)', () {
    test('the upload names the device platform; a device that cannot name it '
        'sends none', () async {
      final mac = SyncDevice(server, platform: 'macos');
      await mac.generate(feed, 'ep-1', vtt('hola'));
      await mac.sync();
      expect(
        server.generatedTranscript('u1', id('ep-1'))!['platform'],
        'macos',
      );
      expect((await row(mac, 'ep-1')).originPlatform, 'macos');

      final unknown = SyncDevice(server);
      await unknown.generate(feed, 'ep-2', vtt('adios'));
      await unknown.sync();
      expect(
        server.generatedTranscript('u1', id('ep-2'))!.containsKey('platform'),
        isFalse,
      );
      expect((await row(unknown, 'ep-2')).originPlatform, isNull);
    });

    test('a pulled item stores the origin platform and tells it; the '
        'generating device is not "other"', () async {
      final mac = SyncDevice(server, platform: 'macos');
      await mac.generate(feed, 'ep-1', vtt('hola'));
      await mac.sync();
      final phone = SyncDevice(server, platform: 'ios');
      await phone.sync();

      expect((await row(phone, 'ep-1')).originPlatform, 'macos');
      final info = (await phone.transcripts.info(feed, 'ep-1'))!;
      expect(info.fromOtherDevice, isTrue);
      expect(info.originPlatform, 'macos');
      final own = (await mac.transcripts.info(feed, 'ep-1'))!;
      expect(own.fromOtherDevice, isFalse);
      expect(own.originPlatform, 'macos');
    });

    test('a missing or null platform reads as unknown (an older server); an '
        'unknown extra field is ignored', () async {
      server.seedGeneratedTranscript(
        'u1',
        feedUrl: feed.toString(),
        guid: 'null',
        sha256: transcriptSha256(utf8.encode(vtt('x'))),
        updatedAt: ms(syncEpoch) + 1000,
      );
      server.seedRawGeneratedTranscript('u1', {
        'id': id('missing'),
        'feed_url': feed.toString(),
        'guid': 'missing',
        'language': 'es',
        'model': 'standard',
        'size': 10,
        'sha256': transcriptSha256(utf8.encode(vtt('y'))),
        'created_at': 0,
        'removed': false,
        'updated_at': ms(syncEpoch) + 1000,
        'device_id': 'other-device',
        'future_field': [1],
      });
      await a.sync();
      for (final guid in ['null', 'missing']) {
        expect((await row(a, guid)).originPlatform, isNull, reason: guid);
      }
    });

    test('a tombstone sent from another device keeps the platform the item '
        'had', () async {
      final mac = SyncDevice(server, platform: 'macos');
      await mac.generate(feed, 'ep-1', vtt('hola'));
      await mac.sync();
      final phone = SyncDevice(server, platform: 'ios', start: mac.now);
      await phone.sync();
      phone.now = phone.now.add(const Duration(minutes: 1));
      await phone.deleteGenerated(feed, 'ep-1');
      await phone.sync();
      final item = server.generatedTranscript('u1', id('ep-1'))!;
      expect(item['removed'], isTrue);
      expect(item['platform'], 'macos');
    });
  });

  group('download', () {
    test('a transcript generated on another device is fetched, verified, '
        'kept, and tells where it came from', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      await a.sync();
      await b.sync();

      expect(b.files.text(feed, 'ep-1'), vtt('hola'));
      final stored = await row(b, 'ep-1');
      expect(stored.downloaded, isTrue);
      expect(stored.originDeviceId, await a.db.deviceId());
      expect(stored.deviceId, await a.db.deviceId());
      expect(stored.language, 'es');
      expect(stored.sha256, transcriptSha256(utf8.encode(vtt('hola'))));
      final info = (await b.transcripts.info(feed, 'ep-1'))!;
      expect(info.fromOtherDevice, isTrue);
      expect(info.downloaded, isTrue);
      expect(info.originDeviceId, await a.db.deviceId());
      expect(
        (await a.transcripts.info(feed, 'ep-1'))!.fromOtherDevice,
        isFalse,
      );
      expect(await b.outbox(), isEmpty, reason: 'applying queues nothing');
    });

    test('a metadata item without a blob waits (not downloaded yet) and is '
        'fetched by a later run', () async {
      final sha = transcriptSha256(utf8.encode(vtt('hola')));
      server.seedGeneratedTranscript(
        'u1',
        feedUrl: feed.toString(),
        guid: 'ep-1',
        sha256: sha,
        updatedAt: ms(b.now),
      );
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), isNull);
      var info = (await b.transcripts.info(feed, 'ep-1'))!;
      expect(info.downloaded, isFalse);
      expect(info.fromOtherDevice, isTrue);

      server.seedBlob('u1', id('ep-1'), utf8.encode(vtt('hola')));
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), vtt('hola'));
      info = (await b.transcripts.info(feed, 'ep-1'))!;
      expect(info.downloaded, isTrue);
    });

    test('a body whose SHA-256 is not the announced one is rejected: nothing '
        'is kept, it stays queued', () async {
      final sha = transcriptSha256(utf8.encode(vtt('hola')));
      server.seedGeneratedTranscript(
        'u1',
        feedUrl: feed.toString(),
        guid: 'ep-1',
        sha256: sha,
        updatedAt: ms(b.now),
      );
      server.seedBlob('u1', id('ep-1'), utf8.encode(vtt('otro texto')));
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), isNull);
      expect((await row(b, 'ep-1')).downloaded, isFalse);

      // A body that is not the announced text under the announced header
      // (the hash is of what was inflated, not of what the header says).
      server.seedRawBlob(
        'u1',
        id('ep-1'),
        gzip.encode(utf8.encode(vtt('otro texto'))),
        sha,
      );
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), isNull);
      expect((await row(b, 'ep-1')).downloaded, isFalse);

      // The same text with a lying header is refused too.
      server.seedRawBlob(
        'u1',
        id('ep-1'),
        gzip.encode(utf8.encode(vtt('hola'))),
        'f' * 64,
      );
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), isNull);
      expect((await row(b, 'ep-1')).downloaded, isFalse);

      // The right blob is accepted by the next run.
      server.seedBlob('u1', id('ep-1'), utf8.encode(vtt('hola')));
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), vtt('hola'));
    });

    test(
      'bytes that are not gzip, or inflate past the cap, are rejected',
      () async {
        final sha = transcriptSha256(utf8.encode(vtt('hola')));
        server.seedGeneratedTranscript(
          'u1',
          feedUrl: feed.toString(),
          guid: 'ep-1',
          sha256: sha,
          updatedAt: ms(b.now),
        );
        server.seedRawBlob('u1', id('ep-1'), utf8.encode('not gzip'), sha);
        await b.sync();
        expect(b.files.text(feed, 'ep-1'), isNull);

        // 6 MiB of zeros compress to a few KiB: a bomb over the 5 MiB cap.
        server.seedRawBlob(
          'u1',
          id('ep-1'),
          gzip.encode(Uint8List(6 * 1024 * 1024)),
          sha,
        );
        await b.sync();
        expect(b.files.text(feed, 'ep-1'), isNull);
        expect((await row(b, 'ep-1')).downloaded, isFalse);
      },
    );

    test('a transcript this device already holds with that hash is not '
        'fetched', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      await a.sync();
      // B made the very same text itself, before it ever synced.
      await b.generate(feed, 'ep-1', vtt('hola'));
      server.events.clear();
      await b.sync();
      expect(server.events.where((e) => e.startsWith('get:')), isEmpty);
      expect((await row(b, 'ep-1')).downloaded, isTrue);
    });

    test('the queue goes one at a time, newest first, and a missing blob does '
        'not stop the others', () async {
      final shas = <String, String>{};
      for (final (i, guid) in ['e1', 'e2', 'e3'].indexed) {
        shas[guid] = transcriptSha256(utf8.encode(vtt(guid)));
        server.seedGeneratedTranscript(
          'u1',
          feedUrl: feed.toString(),
          guid: guid,
          sha256: shas[guid]!,
          updatedAt: ms(b.now) + i,
        );
      }
      server.seedBlob('u1', id('e1'), utf8.encode(vtt('e1')));
      server.seedBlob('u1', id('e3'), utf8.encode(vtt('e3')));
      await b.sync();
      expect(server.events.where((e) => e.startsWith('get:')).toList(), [
        'get:${id('e3')}',
        'get:${id('e2')}',
        'get:${id('e1')}',
      ]);
      expect(b.files.text(feed, 'e1'), vtt('e1'));
      expect(b.files.text(feed, 'e2'), isNull);
      expect(b.files.text(feed, 'e3'), vtt('e3'));
    });

    test(
      'a failed write (disk full) keeps it queued for the next run',
      () async {
        await a.generate(feed, 'ep-1', vtt('hola'));
        await a.sync();
        b.files.failWrites = true;
        await b.sync();
        expect((await row(b, 'ep-1')).downloaded, isFalse);
        b.files.failWrites = false;
        await b.sync();
        expect((await row(b, 'ep-1')).downloaded, isTrue);
        expect(b.files.text(feed, 'ep-1'), vtt('hola'));
      },
    );

    test('an unreachable server stops the queue and keeps every item queued; '
        'the queue survives in the database', () async {
      for (final guid in ['e1', 'e2']) {
        server.seedGeneratedTranscript(
          'u1',
          feedUrl: feed.toString(),
          guid: guid,
          sha256: transcriptSha256(utf8.encode(vtt(guid))),
          updatedAt: ms(b.now),
        );
        server.seedBlob('u1', id(guid), utf8.encode(vtt(guid)));
      }
      server.getFailures.add(const SyncException(SyncFailureKind.network));
      await b.sync();
      expect(
        server.events.where((e) => e.startsWith('get:')),
        hasLength(1),
        reason: 'the second is not tried after a network failure',
      );
      expect(b.files.kept, isEmpty);
      // A fresh engine over the same database (a restart) finishes the work.
      final restarted = b.engineWith();
      await restarted.run();
      await restarted.downloadsDone;
      expect(b.files.text(feed, 'e1'), vtt('e1'));
      expect(b.files.text(feed, 'e2'), vtt('e2'));
    });

    test('an item whose id is not the hash of its feed and GUID, or with a '
        'malformed hash, is ignored', () async {
      final sha = transcriptSha256(utf8.encode(vtt('hola')));
      Map<String, Object?> item(String itemId, String hash) => {
        'id': itemId,
        'feed_url': feed.toString(),
        'guid': 'ep-1',
        'language': 'es',
        'model': 'm',
        'size': 3,
        'sha256': hash,
        'created_at': 0,
        'removed': false,
        'updated_at': ms(b.now),
        'device_id': 'other-device',
      };
      server.seedRawGeneratedTranscript('u1', item('a' * 64, sha));
      server.seedRawGeneratedTranscript('u1', item(id('ep-1'), 'XYZ'));
      await b.sync();
      expect(await b.db.select(b.db.generatedTranscripts).get(), isEmpty);
    });
  });

  group('delete', () {
    test('a local delete is a tombstone with a newer stamp that syncs, frees '
        'the server blob and is the same item for the other device', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      await a.sync();
      final before = (await row(a, 'ep-1')).updatedAt;
      a.now = a.now.add(const Duration(minutes: 1));
      await a.deleteGenerated(feed, 'ep-1');

      final stored = await row(a, 'ep-1');
      expect(stored.removed, isTrue);
      expect(stored.updatedAt.isAfter(before), isTrue);
      expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-1'))});
      await a.sync();

      final item = server.generatedTranscript('u1', id('ep-1'))!;
      expect(item['removed'], isTrue);
      expect(item['sha256'], transcriptSha256(utf8.encode(vtt('hola'))));
      expect(server.blob('u1', id('ep-1')), isNull);
      expect(await a.transcripts.info(feed, 'ep-1'), isNull);
      expect(await a.outbox(), isEmpty);
    });

    test('deleting a transcript that has no row records nothing', () async {
      await a.transcripts.recordDeleted(feed, 'nothing');
      expect(await a.db.select(a.db.generatedTranscripts).get(), isEmpty);
      expect(await a.outbox(), isEmpty);
    });

    test('a pulled tombstone deletes the local file and keeps the row as a '
        'tombstone', () async {
      await a.generate(feed, 'ep-1', vtt('hola'));
      await a.sync();
      await b.sync();
      expect(b.files.text(feed, 'ep-1'), vtt('hola'));

      a.now = a.now.add(const Duration(minutes: 1));
      await a.deleteGenerated(feed, 'ep-1');
      await a.sync();
      await b.sync();

      expect(b.files.text(feed, 'ep-1'), isNull);
      expect((await row(b, 'ep-1')).removed, isTrue);
      expect(await b.transcripts.info(feed, 'ep-1'), isNull);
      expect(await b.outbox(), isEmpty);
    });

    test(
      'a pulled tombstone older than a local regeneration changes nothing',
      () async {
        await a.generate(feed, 'ep-1', vtt('hola'));
        await a.sync();
        await b.sync();
        a.now = a.now.add(const Duration(minutes: 1));
        await a.deleteGenerated(feed, 'ep-1');
        b.now = b.now.add(const Duration(minutes: 2));
        await b.generate(feed, 'ep-1', vtt('nuevo'));
        await a.sync();
        await b.sync();
        expect(b.files.text(feed, 'ep-1'), vtt('nuevo'));
        expect((await row(b, 'ep-1')).removed, isFalse);
        await a.sync();
        expect(a.files.text(feed, 'ep-1'), vtt('nuevo'));
      },
    );

    test('feed transcripts never sync: only what the ledger records is '
        'queued', () async {
      // Nothing but a generated save or delete queues this kind.
      expect(await a.db.select(a.db.generatedTranscripts).get(), isEmpty);
      await a.sync();
      expect(
        server.requests.last['changes'],
        isNot(contains('generated_transcript')),
      );
    });
  });

  group('two devices', () {
    test(
      'the later regeneration wins on both, whichever syncs first',
      () async {
        await a.generate(feed, 'ep-1', vtt('de A'));
        // The server's clock is A's: both clocks move on, B generates later.
        a.now = a.now.add(const Duration(minutes: 5));
        b.now = a.now;
        await b.generate(feed, 'ep-1', vtt('de B'));

        // The older item syncs last: it still loses, and its device takes B's text.
        await b.sync();
        await a.sync();
        await b.sync();

        expect(utf8.decode(server.blob('u1', id('ep-1'))!), vtt('de B'));
        final item = server.generatedTranscript('u1', id('ep-1'))!;
        expect(item['device_id'], await b.db.deviceId());
        expect(a.files.text(feed, 'ep-1'), vtt('de B'));
        expect(b.files.text(feed, 'ep-1'), vtt('de B'));
        final onA = await row(a, 'ep-1');
        expect(onA.downloaded, isTrue);
        expect(onA.originDeviceId, await b.db.deviceId());
        expect(await a.outbox(), isEmpty);
        expect(await b.outbox(), isEmpty);
      },
    );

    test('a device upgraded later pulls everything once and sees a transcript '
        'it missed', () async {
      await a.sync();
      await (a.db.update(a.db.settings)
            ..where((r) => r.key.equals(SyncKeys.historyPulled)))
          .write(const SettingsCompanion(value: Value('8')));
      await b.generate(feed, 'ep-1', vtt('perdido'));
      await b.sync();

      final before = server.requests.length;
      await a.sync();

      expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
      expect(a.files.text(feed, 'ep-1'), vtt('perdido'));
      expect(await a.setting(SyncKeys.historyPulled), SyncKeys.fullPullLevel);
      expect(SyncKeys.fullPullLevel, '10');
    });

    test(
      'the account-bind snapshot sends the transcripts this device holds '
      '(blob first) and tombstones, never one it has not downloaded',
      () async {
        await a.generate(feed, 'ep-1', vtt('uno'));
        await a.generate(feed, 'ep-2', vtt('dos'));
        await a.deleteGenerated(feed, 'ep-2');
        await a.db
            .into(a.db.generatedTranscripts)
            .insert(
              GeneratedTranscriptsCompanion.insert(
                id: id('ep-3'),
                feedUrl: feed.toString(),
                guid: 'ep-3',
                size: 3,
                sha256: 'a' * 64,
                createdAt: DateTime.utc(2026, 5, 1),
                updatedAt: DateTime.utc(2026, 5, 1),
                deviceId: 'dev-x',
              ),
            );
        await a.db.delete(a.db.syncOutbox).go();
        await a.engine.reset();
        await a.sync();

        expect(server.blob('u1', id('ep-1')), isNotNull);
        expect(
          server.generatedTranscript('u1', id('ep-1'))!['removed'],
          isFalse,
        );
        expect(
          server.generatedTranscript('u1', id('ep-2'))!['removed'],
          isTrue,
        );
        expect(server.generatedTranscript('u1', id('ep-3')), isNull);
        expect(await a.outbox(), isEmpty);
      },
    );
  });

  group('a transcript regenerated while its sync is running', () {
    test('an upload in flight never lets the new metadata go out with bytes '
        'that were not uploaded; the next run uploads the new bytes first, '
        'then the metadata', () async {
      await a.generate(feed, 'ep-1', vtt('viejo'));
      final entered = Completer<void>();
      final release = Completer<void>();
      server.duringPut = (_) async {
        if (!entered.isCompleted) entered.complete();
        await release.future;
      };

      final run = a.sync();
      await entered.future;
      a.now = a.now.add(const Duration(minutes: 1));
      await a.generate(feed, 'ep-1', vtt('nuevo'));
      release.complete();
      await run;
      server.duringPut = null;

      // The server never learns a hash whose bytes it does not hold.
      final announced = server.generatedTranscript('u1', id('ep-1'));
      expect(announced, isNull);
      expect(await a.outbox(), {(SyncKind.generatedTranscript, id('ep-1'))});

      server.events.clear();
      await a.sync();
      expect(
        server.events
            .where((e) => e.startsWith('put:') || e == 'sync')
            .toList(),
        ['sync', 'put:${id('ep-1')}', 'sync'],
      );
      expect(utf8.decode(server.blob('u1', id('ep-1'))!), vtt('nuevo'));
      expect(
        server.generatedTranscript('u1', id('ep-1'))!['sha256'],
        transcriptSha256(utf8.encode(vtt('nuevo'))),
      );
      expect(await a.outbox(), isEmpty);
    });

    test('a background download paused before it writes never overwrites the '
        'newer local regeneration, its bytes or its row', () async {
      await a.generate(feed, 'ep-1', vtt('viejo'));
      await a.sync();

      final entered = Completer<void>();
      final release = Completer<void>();
      b.files.beforeWrite = () async {
        if (!entered.isCompleted) entered.complete();
        await release.future;
      };
      await b.engine.run();
      await entered.future;

      // Regenerated on b, straight into the file slot (the gate is on write).
      b.now = b.now.add(const Duration(minutes: 1));
      final fresh = Uint8List.fromList(utf8.encode(vtt('nuevo')));
      b.files.kept[id('ep-1')] = fresh;
      await b.transcripts.recordSaved(feed, 'ep-1', fresh);
      release.complete();
      await b.engine.downloadsDone;

      expect(b.files.text(feed, 'ep-1'), vtt('nuevo'));
      final stored = await row(b, 'ep-1');
      expect(stored.sha256, transcriptSha256(fresh));
      expect(stored.downloaded, isTrue);
    });
  });
}
