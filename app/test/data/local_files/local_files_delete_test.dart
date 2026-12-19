import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/chapters/companion_http.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/transcript_search_index.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/data/transcripts/transcripts_service.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../support/fake_download_manager.dart';

class GatedIndex extends DriftTranscriptIndex {
  GatedIndex(super.db);
  String? victim;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> replace(
    Uri feedUrl,
    String guid,
    Transcript transcript, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  }) async {
    if (guid == victim) {
      entered.complete();
      await release.future;
    }
    await super.replace(
      feedUrl,
      guid,
      transcript,
      source: source,
      stamp: stamp,
    );
  }
}

/// Deleting a local file while a transcript index write for it is pending (S3).
void main() {
  late Directory root;
  late AppDatabase db;
  setUp(() {
    root = Directory.systemTemp.createTempSync('local_delete_');
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });
  File source(String name, List<int> bytes) =>
      File('${root.path}/$name')..writeAsBytesSync(bytes);
  test(
    'deleting while a transcript index write is pending leaves no orphan',
    () async {
      final store = GeneratedTranscriptStore(
        directory: () async => Directory('${root.path}/vtt'),
      );
      final lib = DriftLocalFileLibrary(
        db,
        directory: () async => Directory('${root.path}/audio'),
        transcripts: store,
      );
      List<int> mp3() => [
        for (var i = 0; i < 8; i++) ...[
          0xff,
          0xfb,
          0x90,
          0,
          ...List.filled(413, 0),
        ],
      ];
      final a = await lib.import(source('a.mp3', mp3()).path);
      final b = await lib.import(source('b.mp3', mp3()).path);
      final index = GatedIndex(db)..victim = a.id;
      final service = TranscriptsService(
        http: CompanionHttp(
          client: MockClient((_) async => throw StateError('unexpected HTTP')),
          userAgent: 'test',
        ),
        store: FakeDownloadManager(),
        deviceLanguage: () => 'en',
        generated: store,
        index: index,
      );
      final vtt = Uint8List.fromList(
        utf8.encode('WEBVTT\n\n00:00:00.000 --> 00:00:02.000\ntest line\n'),
      );
      expect(await service.write(localFilesFeedUrl, b.id, vtt), isTrue);
      final writing = service.write(localFilesFeedUrl, a.id, vtt);
      await index.entered.future;
      try {
        await lib.delete(a.id);
      } finally {
        index.release.complete();
        await writing;
      }
      expect(await store.read(localFilesFeedUrl, a.id), isNull);
      expect(await index.entry(localFilesFeedUrl, a.id), isNull);
      expect(await store.read(localFilesFeedUrl, b.id), vtt);
      expect(await index.entry(localFilesFeedUrl, b.id), isNotNull);
    },
  );
}
