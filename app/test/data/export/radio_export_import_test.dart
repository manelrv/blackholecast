import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/export/archive_data_exporter.dart';
import 'package:blackholecast/data/export/archive_data_importer.dart';
import 'package:blackholecast/data/sync/sync_engine.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/domain/data_export.dart';
import 'package:blackholecast/domain/data_import.dart';
import 'package:blackholecast/domain/radio_favourites.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// D39 and D52: the favourite radio stations in the data export archive
/// (`radio.json`) and in its import. The archive is the open format of
/// `export_readme.dart`; the import merges with the sync rule.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final exportedAt = DateTime.utc(2026, 12, 7, 9, 30);

  late Directory scratch;
  late FakeSyncServer server;
  late SyncDevice src;
  late SyncDevice dst;
  late ArchiveDataImporter importer;

  FavouriteStation station(
    String id, {
    String? name,
    String? favicon,
    String? country = 'ES',
    List<String> languages = const ['ca', 'es'],
    bool hls = false,
  }) => FavouriteStation(
    id: id,
    name: name ?? 'Radio $id',
    streamUrl: 'https://live.test/$id',
    favicon: favicon,
    countryCode: country,
    languages: languages,
    hls: hls,
  );

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('radio_export_test');
    server = FakeSyncServer(clock: () => dst.now);
    src = SyncDevice(server, start: DateTime.utc(2026, 12, 7, 8));
    dst = SyncDevice(server, start: DateTime.utc(2026, 12, 7, 12));
    importer = ArchiveDataImporter(
      engine: SyncEngine.merging(db: dst.db, clock: () => dst.now),
      tempDirectory: () async =>
          Directory('${scratch.path}/tmp')..createSync(recursive: true),
      clock: () => dst.now,
    );
  });
  tearDown(() async {
    await scratch.delete(recursive: true);
  });

  Future<Uint8List> export(AppDatabase db) => ArchiveDataExporter(
    db: db,
    transcripts: GeneratedTranscriptStore(
      directory: () async => Directory('${scratch.path}/transcripts'),
    ),
    tempDirectory: () async =>
        Directory('${scratch.path}/export_tmp')..createSync(recursive: true),
    clock: () => exportedAt,
  ).export().then((e) => e.bytes);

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

  Map<String, Object?> doc(Map<String, List<int>> files, String name) =>
      jsonDecode(utf8.decode(files[name]!)) as Map<String, Object?>;

  List<Map<String, Object?>> favourites(Map<String, List<int>> files) =>
      (doc(files, 'radio.json')['radioFavourites'] as List)
          .cast<Map<String, Object?>>();

  Map<String, List<int>> editedRadio(
    Map<String, List<int>> files,
    void Function(Map<String, Object?> radio) change,
  ) {
    final radio = doc(files, 'radio.json');
    change(radio);
    return {...files, 'radio.json': utf8.encode(jsonEncode(radio))};
  }

  Future<List<RadioFavouriteRow>> rows(AppDatabase db) => (db.select(
    db.radioFavourites,
  )..orderBy([(f) => OrderingTerm.asc(f.stationId)])).get();

  Future<Set<(String, String)>> outbox(AppDatabase db) async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  Future<Map<String, List<String>>> raw(AppDatabase db) async {
    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' ORDER BY name",
        )
        .get();
    return {
      for (final t in tables)
        t.read<String>('name'): [
          for (final r
              in await db
                  .customSelect('SELECT * FROM "${t.read<String>('name')}"')
                  .get())
            r.data.toString(),
        ]..sort(),
    };
  }

  group('export', () {
    test('radio.json lists the favourites in order, tombstones included, '
        'with the whole snapshot of each', () async {
      await src.radio.add(station('curated:rac1', name: 'RAC1'));
      await src.radio.add(
        station(
          'uuid-2',
          name: 'Flaix',
          favicon: 'https://img.test/f.png',
          country: null,
          languages: const [],
          hls: true,
        ),
      );
      await src.radio.add(station('gone'));
      await src.radio.remove('gone');
      await src.radio.move('uuid-2', 0);

      final files = unzip(await export(src.db));
      final radio = doc(files, 'radio.json');
      expect(radio['formatVersion'], exportFormatVersion);
      expect(radio['exportedAt'], '2026-12-07T09:30:00.000Z');
      final deviceId = await src.db.deviceId();
      final items = favourites(files);
      expect(
        [for (final f in items) (f['stationId'], f['position'], f['removed'])],
        [('uuid-2', 0, false), ('curated:rac1', 1, false), ('gone', 2, true)],
      );
      expect(items.first, {
        'stationId': 'uuid-2',
        'name': 'Flaix',
        'streamUrl': 'https://live.test/uuid-2',
        'favicon': 'https://img.test/f.png',
        'countryCode': null,
        'languages': <Object?>[],
        'hls': true,
        'position': 0,
        'removed': false,
        'updatedAt': items.first['updatedAt'],
        'deviceId': deviceId,
      });
      expect(items[1]['languages'], ['ca', 'es']);
      expect(items[1]['countryCode'], 'ES');
      expect(items[1]['favicon'], isNull);
      expect(DateTime.parse(items.first['updatedAt']! as String).isUtc, isTrue);
    });

    test('with no favourites the file is there with an empty list', () async {
      final files = unzip(await export(src.db));
      expect(favourites(files), isEmpty);
    });

    test('a credential in a stored URL never reaches the archive', () async {
      await src.db
          .into(src.db.radioFavourites)
          .insert(
            RadioFavouritesCompanion.insert(
              stationId: 'x',
              name: 'X',
              streamUrl: 'https://user:PRIVATE-PASSWORD@live.test/x',
              favicon: const Value('https://user:PRIVATE-PASSWORD@img.test/x'),
              position: 0,
              updatedAt: DateTime.utc(2026, 12, 1),
              deviceId: 'dev-a',
            ),
          );
      final files = unzip(await export(src.db));
      final text = utf8.decode(files['radio.json']!);
      expect(text, isNot(contains('PRIVATE-PASSWORD')));
      expect(favourites(files).single['streamUrl'], 'https://live.test/x');
    });

    test(
      'the README documents radio.json and what an older archive means',
      () async {
        final files = unzip(await export(src.db));
        final readme = utf8.decode(files['README.md']!);
        expect(readme, contains('`radio.json`'));
        for (final key in [
          'radioFavourites',
          'stationId',
          'streamUrl',
          'favicon',
          'countryCode',
          'languages',
          'hls',
          'position',
          'removed',
        ]) {
          expect(readme, contains(key), reason: key);
        }
        expect(readme, contains('Archives\n  made before live radio'));
      },
    );
  });

  group('import', () {
    test('a round trip reproduces the favourites: order, snapshot and '
        'tombstone; the winners are queued for sync', () async {
      await src.radio.add(
        station('a', name: 'Alpha', favicon: 'https://i.test/a'),
      );
      await src.radio.add(station('b', hls: true, languages: const []));
      await src.radio.add(station('c', country: null));
      await src.radio.remove('c');
      await src.radio.move('b', 0);

      final summary = await importer.import(await export(src.db));

      final imported = await rows(dst.db);
      final source = await rows(src.db);
      expect(
        [
          for (final r in imported)
            (
              r.stationId,
              r.name,
              r.streamUrl,
              r.favicon,
              r.countryCode,
              r.languages,
              r.hls,
              r.position,
              r.removed,
              r.updatedAt.toUtc(),
              r.deviceId,
            ),
        ],
        [
          for (final r in source)
            (
              r.stationId,
              r.name,
              r.streamUrl,
              r.favicon,
              r.countryCode,
              r.languages,
              r.hls,
              r.position,
              r.removed,
              r.updatedAt.toUtc(),
              r.deviceId,
            ),
        ],
      );
      expect(
        [for (final f in await dst.radio.watchAll().first) f.id],
        ['b', 'a'],
      );
      expect(await outbox(dst.db), {
        ('radio_favourite', 'a'),
        ('radio_favourite', 'b'),
        ('radio_favourite', 'c'),
      });
      expect(summary.counts[DataImportType.radio]?.added, 3);
      expect(summary.counts[DataImportType.radio]?.updated, 0);
    });

    test('importing it again changes nothing and queues nothing', () async {
      await src.radio.add(station('a'));
      final zip = await export(src.db);
      await importer.import(zip);
      final before = await raw(dst.db);
      final again = await importer.import(zip);
      expect(await raw(dst.db), before);
      expect(again.counts[DataImportType.radio]?.skipped, 1);
      expect(again.counts[DataImportType.radio]?.added, 0);
    });

    test('merges by stamp: a newer local favourite stays, an older one is '
        'replaced, and one the archive lacks is kept', () async {
      await src.radio.add(station('older', name: 'Archive older'));
      await src.radio.add(station('newer', name: 'Archive newer'));
      final zip = await export(src.db);

      dst.now = DateTime.utc(2026, 12, 7, 6);
      await dst.radio.add(station('older', name: 'Local older'));
      dst.now = DateTime.utc(2026, 12, 7, 12);
      await dst.radio.add(station('newer', name: 'Local newer'));
      await dst.radio.add(station('mine', name: 'Only here'));

      final summary = await importer.import(zip);
      final byId = {for (final r in await rows(dst.db)) r.stationId: r};
      expect(byId['older']!.name, 'Archive older');
      expect(byId['newer']!.name, 'Local newer');
      expect(byId['mine']!.name, 'Only here');
      expect(byId['mine']!.removed, isFalse);
      expect(summary.counts[DataImportType.radio]?.updated, 1);
      expect(summary.counts[DataImportType.radio]?.skipped, 1);
    });

    test(
      'a newer tombstone in the archive removes the local favourite',
      () async {
        dst.now = DateTime.utc(2026, 12, 7, 6);
        await dst.radio.add(station('a'));
        await src.radio.add(station('a'));
        await src.radio.remove('a');
        // The import moment is after the archive's stamps (they would be
        // clamped to it otherwise).
        dst.now = DateTime.utc(2026, 12, 7, 12);
        await importer.import(await export(src.db));
        expect(await dst.radio.watchAll().first, isEmpty);
        expect((await rows(dst.db)).single.removed, isTrue);
      },
    );

    test('an archive made before live radio has no radio.json and imports '
        'as before, leaving the local favourites as they are', () async {
      await src.radio.add(station('a'));
      await dst.radio.add(station('mine'));
      final files = unzip(await export(src.db))..remove('radio.json');
      final before = await raw(dst.db);
      final summary = await importer.import(zip(files));
      expect(summary.counts.containsKey(DataImportType.radio), isFalse);
      expect(await raw(dst.db), before);
      expect(
        [for (final f in await dst.radio.watchAll().first) f.id],
        ['mine'],
      );
    });

    test('a station the sync limits refuse is skipped, not imported, and '
        'counted', () async {
      await src.radio.add(station('good'));
      await src.radio.add(station('bad'));
      final files = editedRadio(unzip(await export(src.db)), (radio) {
        for (final f in (radio['radioFavourites'] as List).cast<Map>()) {
          if (f['stationId'] == 'bad') f['streamUrl'] = 'ftp://live.test/bad';
        }
      });
      final summary = await importer.import(zip(files));
      expect([for (final r in await rows(dst.db)) r.stationId], ['good']);
      expect(summary.counts[DataImportType.radio]?.added, 1);
      expect(summary.counts[DataImportType.radio]?.skipped, 1);
    });
  });

  group('a refused radio.json writes nothing', () {
    late Map<String, List<int>> files;
    late Map<String, List<String>> before;

    setUp(() async {
      await dst.radio.add(station('mine'));
      await src.radio.add(station('a'));
      files = unzip(await export(src.db));
      before = await raw(dst.db);
    });

    Future<void> refused(
      Map<String, List<int>> edited,
      DataImportFailure failure,
    ) async {
      await expectLater(
        importer.import(zip(edited)),
        throwsA(
          isA<DataImportException>()
              .having((e) => e.failure, 'failure', failure)
              .having((e) => e.file, 'file', 'radio.json'),
        ),
      );
      expect(await raw(dst.db), before);
    }

    void breaks(String what, void Function(Map<String, Object?> item) change) {
      test(what, () async {
        await refused(
          editedRadio(files, (radio) {
            change(
              (radio['radioFavourites'] as List).first as Map<String, Object?>,
            );
          }),
          DataImportFailure.malformed,
        );
      });
    }

    breaks('a missing key', (i) => i.remove('streamUrl'));
    breaks('a value of the wrong type', (i) => i['hls'] = 'yes');
    breaks(
      'languages that are not a list of text',
      (i) => i['languages'] = [1],
    );
    breaks('a position that is not a whole number', (i) => i['position'] = 1.5);
    breaks(
      'a time that is not UTC ISO 8601',
      (i) => i['updatedAt'] = '2026-12-01T10:00:00',
    );
    breaks('a country that is not text', (i) => i['countryCode'] = 5);

    test('a list that is not a list', () async {
      await refused(
        editedRadio(files, (radio) => radio['radioFavourites'] = {}),
        DataImportFailure.malformed,
      );
    });

    test('a file that does not parse', () async {
      await refused({
        ...files,
        'radio.json': utf8.encode('{not json'),
      }, DataImportFailure.malformed);
    });

    test('a newer formatVersion', () async {
      await refused(
        editedRadio(
          files,
          (radio) => radio['formatVersion'] = exportFormatVersion + 1,
        ),
        DataImportFailure.unsupportedVersion,
      );
    });
  });
}
