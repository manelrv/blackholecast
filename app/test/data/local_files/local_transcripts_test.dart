import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// S4: a transcript generated for a file of My files stays on the device
/// (stored and searchable, never queued or uploaded) and goes with the file.
void main() {
  final vtt = Uint8List.fromList(
    utf8.encode('WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nhola\n'),
  );

  test('a local file\'s generated transcript leaves no ledger row and no '
      'outbox entry, a normal episode\'s still does', () async {
    final server = FakeSyncServer(clock: () => syncEpoch);
    final d = SyncDevice(server);
    final feed = Uri.parse('https://a.example.com/feed');

    await d.transcripts.recordSaved(localFilesFeedUrl, 'f1', vtt);
    await d.transcripts.recordExisting(localFilesFeedUrl, 'f2', vtt);
    await d.transcripts.recordDeleted(localFilesFeedUrl, 'f1');
    expect(await d.outbox(), isEmpty);
    expect(await d.db.select(d.db.generatedTranscripts).get(), isEmpty);

    await d.transcripts.recordSaved(feed, 'g1', vtt);
    expect((await d.outbox()).map((o) => o.$1), ['generated_transcript']);
    final rows = await d.db.select(d.db.generatedTranscripts).get();
    expect(rows.single.feedUrl, feed.toString());

    await d.sync();
    expect(
      server.requests.map(jsonEncode).join(),
      isNot(contains('blackholecast-local')),
    );
  });

  group('deleting a local file', () {
    late Directory scratch;
    late AppDatabase db;
    late GeneratedTranscriptStore store;
    late DriftLocalFileLibrary library;

    setUp(() {
      scratch = Directory.systemTemp.createTempSync('local_transcripts');
      db = AppDatabase(NativeDatabase.memory());
      store = GeneratedTranscriptStore(
        directory: () async => Directory('${scratch.path}/transcripts'),
      );
      library = DriftLocalFileLibrary(
        db,
        directory: () async => Directory('${scratch.path}/my_files'),
        transcripts: store,
      );
    });
    tearDown(() async {
      await db.close();
      scratch.deleteSync(recursive: true);
    });

    Future<int> count(String table, String guid) async =>
        (await db
                .customSelect(
                  'SELECT COUNT(*) AS n FROM $table WHERE feed_url = ?1 AND guid = ?2',
                  variables: [
                    Variable.withString(localFilesFeedUrlText),
                    Variable.withString(guid),
                  ],
                )
                .getSingle())
            .read<int>('n');

    test(
      'removes its transcript file and search rows, and only its own',
      () async {
        final src = File('${scratch.path}/a.mp3')
          ..writeAsBytesSync([
            for (var i = 0; i < 8; i++) ...[
              0xff,
              0xfb,
              0x90,
              0x00,
              ...List.filled(413, 0),
            ],
          ]);
        final file = await library.import(src.path);
        for (final guid in [file.id, 'other']) {
          await store.write(localFilesFeedUrl, guid, vtt);
          await db.customStatement(
            "INSERT INTO transcript_lines (feed_url, guid, start_ms, text) VALUES (?, ?, 0, 'hola')",
            [localFilesFeedUrlText, guid],
          );
          await db.customStatement(
            "INSERT INTO transcript_indexed VALUES (?, ?, 'generated', 1, 's')",
            [localFilesFeedUrlText, guid],
          );
        }

        await library.delete(file.id);

        expect(await store.read(localFilesFeedUrl, file.id), isNull);
        expect(await count('transcript_lines', file.id), 0);
        expect(await count('transcript_indexed', file.id), 0);
        expect(await store.read(localFilesFeedUrl, 'other'), isNotNull);
        expect(await count('transcript_lines', 'other'), 1);
      },
    );
  });
}
