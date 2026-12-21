import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/id3_builder.dart';

/// Some MPEG-1 Layer III frame headers (128 kbit/s, 44.1 kHz) followed by
/// zeros: enough for the parser to recognise an MP3 without tags.
Uint8List _mpegFrames() => Uint8List.fromList([
  for (var i = 0; i < 8; i++) ...[
    0xff,
    0xfb,
    0x90,
    0x00,
    ...List.filled(413, 0),
  ],
]);

final _png = Uint8List.fromList([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4, //
]);

Uint8List _taggedMp3() => Uint8List.fromList([
  ...id3Tag([
    id3Frame('TIT2', id3Text('The Title')),
    id3Frame('TPE1', id3Text('The Artist')),
    id3Frame('TALB', id3Text('The Album')),
    id3Frame('APIC', [0, ...'image/png'.codeUnits, 0, 3, 0, ..._png]),
  ]),
  ..._mpegFrames(),
]);

void main() {
  late Directory scratch;
  late Directory storage;
  late AppDatabase db;
  late DriftLocalFileLibrary library;
  var now = DateTime.utc(2026, 12, 19, 10);

  File source(String name, List<int> bytes) =>
      File('${scratch.path}/$name')..writeAsBytesSync(bytes);

  List<String> stored() => storage.existsSync()
      ? storage.listSync().map((e) => e.path.split('/').last).toList()
      : <String>[];

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('local_files_test');
    storage = Directory('${scratch.path}/my_files');
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 12, 19, 10);
    library = DriftLocalFileLibrary(
      db,
      directory: () async => storage,
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  test(
    'import copies the file into storage and reads its tags and cover',
    () async {
      final src = source('song.mp3', _taggedMp3());

      final file = await library.import(src.path);

      expect(file.title, 'The Title');
      expect(file.artist, 'The Artist');
      expect(file.album, 'The Album');
      expect(file.originalName, 'song.mp3');
      expect(file.mimeType, 'audio/mpeg');
      expect(file.addedAt, now);
      expect(file.renamedTitle, isNull);
      expect(file.displayTitle, 'The Title');
      expect(file.sizeBytes, src.lengthSync());
      expect(file.path, startsWith(storage.path));
      expect(File(file.path).readAsBytesSync(), src.readAsBytesSync());
      expect(File(file.coverPath!).readAsBytesSync(), _png);
      expect(
        stored(),
        unorderedEquals(['${file.id}.mp3', '${file.id}.cover.png']),
      );
      expect(file.id, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(src.existsSync(), isTrue, reason: 'the original is left alone');
      expect(await library.get(file.id), isNotNull);
      expect(await db.select(db.podcasts).get(), isEmpty);
      expect(await db.select(db.episodes).get(), isEmpty);
    },
  );

  test('an untagged file takes its file name, without the extension, as '
      'title; originalName wins over a temporary path', () async {
    final src = source('tmp_4711.mp3', _mpegFrames());

    final file = await library.import(
      src.path,
      originalName: 'Kaos2 - Episode 3.mp3',
    );

    expect(file.title, 'Kaos2 - Episode 3');
    expect(file.originalName, 'Kaos2 - Episode 3.mp3');
    expect(file.artist, isNull);
    expect(file.album, isNull);
    expect(file.coverPath, isNull);
    expect(stored(), ['${file.id}.mp3']);
  });

  test(
    'a file that is not audio is refused and nothing is left behind',
    () async {
      final text = source('notes.mp3', 'just some text, no audio'.codeUnits);
      final other = source('cover.jpg', _png);

      for (final src in [text, other]) {
        await expectLater(
          library.import(src.path),
          throwsA(
            isA<LocalFileImportException>().having(
              (e) => e.failure,
              'failure',
              LocalFileImportFailure.unsupported,
            ),
          ),
        );
      }
      expect(await db.select(db.localFiles).get(), isEmpty);
      expect(stored(), isEmpty);
    },
  );

  test(
    'a source that cannot be read is refused and nothing is left behind',
    () async {
      await expectLater(
        library.import('${scratch.path}/missing.mp3'),
        throwsA(
          isA<LocalFileImportException>().having(
            (e) => e.failure,
            'failure',
            LocalFileImportFailure.unreadable,
          ),
        ),
      );
      expect(await db.select(db.localFiles).get(), isEmpty);
      expect(stored(), isEmpty);
    },
  );

  test('a copy that fails to store leaves no file and no row', () async {
    // The storage "folder" is a file: the copy cannot be written.
    File(storage.path).createSync();
    final src = source('song.mp3', _taggedMp3());

    await expectLater(
      library.import(src.path),
      throwsA(
        isA<LocalFileImportException>().having(
          (e) => e.failure,
          'failure',
          LocalFileImportFailure.unreadable,
        ),
      ),
    );
    expect(await db.select(db.localFiles).get(), isEmpty);
  });

  test('delete removes the row, the copy, the cover and the listening state of '
      'that file only', () async {
    final a = await library.import(source('a.mp3', _taggedMp3()).path);
    final b = await library.import(source('b.mp3', _mpegFrames()).path);
    final at = DateTime.utc(2026, 12, 19);
    Future<void> state(String feed, String guid) => db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feed,
            guid: guid,
            updatedAt: at,
            deviceId: 'd',
          ),
        );
    await state(localFilesFeedUrlText, a.id);
    await state(localFilesFeedUrlText, b.id);
    await state('https://a.example.com/feed', a.id);
    await db
        .into(db.listeningHistory)
        .insert(
          ListeningHistoryCompanion.insert(
            feedUrl: localFilesFeedUrlText,
            guid: a.id,
            listenedAt: at,
            episodeTitle: 'x',
            podcastTitle: '',
            enclosureUrl: 'x',
            updatedAt: at,
            deviceId: 'd',
          ),
        );

    await library.delete(a.id);

    expect(await library.get(a.id), isNull);
    expect(await library.get(b.id), isNotNull);
    expect(stored(), ['${b.id}.mp3']);
    expect(
      [
        for (final s in await db.select(db.episodeStates).get())
          (s.feedUrl, s.guid),
      ],
      unorderedEquals([
        (localFilesFeedUrlText, b.id),
        ('https://a.example.com/feed', a.id),
      ]),
    );
    expect(await db.select(db.listeningHistory).get(), isEmpty);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
    await library.delete(a.id); // already gone: nothing happens
  });

  test(
    'removeStrays deletes the files no row claims and keeps the others',
    () async {
      final a = await library.import(source('a.mp3', _taggedMp3()).path);
      File('${storage.path}/orphan.mp3').writeAsBytesSync([1, 2, 3]);

      await library.removeStrays();

      expect(stored(), unorderedEquals(['${a.id}.mp3', '${a.id}.cover.png']));
    },
  );

  test(
    'watchAll lists the newest first and watchTotalBytes sums the copies',
    () async {
      final a = await library.import(source('a.mp3', _taggedMp3()).path);
      now = now.add(const Duration(minutes: 1));
      final b = await library.import(source('b.mp3', _mpegFrames()).path);

      expect(
        [for (final f in await library.watchAll().first) f.id],
        [b.id, a.id],
      );
      expect(await library.watchTotalBytes().first, a.sizeBytes + b.sizeBytes);

      await library.delete(b.id);
      expect(await library.watchTotalBytes().first, a.sizeBytes);
    },
  );
}
