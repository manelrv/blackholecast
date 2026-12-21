import 'dart:io';
import 'dart:typed_data';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/id3_builder.dart';

/// S15 of `odd/tasks/i42-local-audio.md` (also S4, S6): an untagged file whose
/// name carries an iVoox id takes the title, podcast and cover of the stored
/// episode of a followed podcast, with no network and nothing synced.
Uint8List _mpegFrames() => Uint8List.fromList([
  for (var i = 0; i < 8; i++) ...[
    0xff,
    0xfb,
    0x90,
    0x00,
    ...List.filled(413, 0),
  ],
]);

const _name = 'lode17x10doctordoomcomics-orbitadeendor-ivoox185319262.mp3';
const _feed = 'https://feeds.ivoox.com/feed_fg_f113302_filtro_1.xml';

void main() {
  late Directory scratch;
  late AppDatabase db;
  late DriftLocalFileLibrary library;

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('local_ivoox_');
    db = AppDatabase(NativeDatabase.memory());
    library = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${scratch.path}/my_files'),
    );
  });
  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  Future<void> follow({
    String feed = _feed,
    String title = 'La Órbita de Endor',
    String? image = 'https://img.example.com/podcast.jpg',
    bool removed = false,
  }) => db
      .into(db.podcasts)
      .insert(
        PodcastsCompanion.insert(
          feedUrl: feed,
          title: title,
          type: 'episodic',
          imageUrl: Value(image),
          addedAt: DateTime.utc(2026),
          removed: Value(removed),
          updatedAt: DateTime.utc(2026),
          deviceId: 'dev',
        ),
      );

  Future<void> episode({
    String feed = _feed,
    String guid = 'https://www.ivoox.com/185319262',
    String title = 'LODE 17x10 – DOCTOR DOOM en los cómics',
    String enclosure = 'https://www.ivoox.com/lode-17x10-doctor-doom-comics_mf_185319262_feed_1.mp3?d=x',
    String? image = 'https://img.example.com/episode.jpg',
  }) => db
      .into(db.episodes)
      .insert(
        EpisodesCompanion.insert(
          feedUrl: feed,
          guid: guid,
          feedIndex: 0,
          title: title,
          enclosureUrl: enclosure,
          imageUrl: Value(image),
          type: 'full',
        ),
      );

  Future<LocalFile> importFile({String name = _name, List<int>? bytes}) async {
    final source = File('${scratch.path}/tmp.mp3')
      ..writeAsBytesSync(bytes ?? _mpegFrames());
    return library.import(source.path, originalName: name);
  }

  test('matches by the guid form: title, podcast as artist and album, and '
      'the episode image as cover', () async {
    await follow();
    await episode(enclosure: 'https://cdn.example.com/other.mp3');
    final file = await importFile();

    expect(file.title, 'LODE 17x10 – DOCTOR DOOM en los cómics');
    expect(file.displayTitle, file.title);
    expect(file.artist, 'La Órbita de Endor');
    expect(file.album, 'La Órbita de Endor');
    expect(file.coverUrl, Uri.parse('https://img.example.com/episode.jpg'));
    expect(file.coverPath, isNull);
    expect(file.episode.imageUrl, file.coverUrl);
    expect(file.podcast.imageUrl, file.coverUrl);
    expect(file.originalName, _name);
    expect((await library.get(file.id))!.coverUrl, file.coverUrl);
  });

  test('matches by the enclosure form _mf_<id>_ when the guid differs and '
      'falls back to the podcast image', () async {
    await follow();
    await episode(guid: 'opaque-guid', image: null);
    final file = await importFile();

    expect(file.title, 'LODE 17x10 – DOCTOR DOOM en los cómics');
    expect(file.coverUrl, Uri.parse('https://img.example.com/podcast.jpg'));
  });

  test('only the exact guid form matches: a slug path or a longer id does '
      'not', () async {
    await follow();
    await episode(
      guid: 'https://www.ivoox.com/es/x/185319262',
      enclosure: 'https://cdn.example.com/a.mp3',
    );
    await episode(
      guid: 'https://www.ivoox.com/9185319262',
      enclosure: 'https://cdn.example.com/b.mp3',
    );
    expect((await importFile()).album, isNull);
    await episode(
      guid: 'https://ivoox.com/185319262',
      enclosure: 'https://cdn.example.com/c.mp3',
    );
    expect((await importFile()).album, 'La Órbita de Endor');
  });

  test('no match: podcast not followed, other id, no id in the name', () async {
    await follow(removed: true);
    await episode();
    var file = await importFile();
    expect(file.title, _name.replaceAll('.mp3', ''));
    expect(file.artist, isNull);
    expect(file.coverUrl, isNull);

    await db
        .update(db.podcasts)
        .write(const PodcastsCompanion(removed: Value(false)));
    file = await importFile(name: 'a-ivoox185319263.mp3');
    expect(file.title, 'a-ivoox185319263');
    expect(file.album, isNull);
    file = await importFile(name: 'plain.mp3');
    expect(file.album, isNull);
  });

  test('embedded tags win field by field', () async {
    await follow();
    await episode();
    final onlyTitle = Uint8List.fromList([
      ...id3Tag([id3Frame('TIT2', id3Text('Tag title'))]),
      ..._mpegFrames(),
    ]);
    var file = await importFile(bytes: onlyTitle);
    expect(file.title, 'Tag title');
    expect(file.artist, 'La Órbita de Endor');
    expect(file.album, 'La Órbita de Endor');
    expect(file.coverUrl, isNotNull);

    final allTags = Uint8List.fromList([
      ...id3Tag([
        id3Frame('TIT2', id3Text('T')),
        id3Frame('TPE1', id3Text('A')),
        id3Frame('TALB', id3Text('B')),
        id3Frame('APIC', [
          0, ...'image/png'.codeUnits, 0, 3, 0, 1, 2, 3, 4, //
        ]),
      ]),
      ..._mpegFrames(),
    ]);
    file = await importFile(bytes: allTags);
    expect(
      (file.title, file.artist, file.album, file.coverUrl),
      ('T', 'A', 'B', null),
    );
    expect(file.coverPath, isNotNull);
  });

  test('a rename wins over the matched title, before and after', () async {
    await follow();
    await episode();
    final file = await importFile();
    await library.rename(file.id, 'Mine');
    expect((await library.get(file.id))!.displayTitle, 'Mine');

    final late = await _importBeforeFollow(db, library, scratch);
    await library.rename(late.id, 'Mine too');
    await follow(feed: 'https://other.example.com/f');
    await episode(
      feed: 'https://other.example.com/f',
      guid: 'https://www.ivoox.com/777777',
    );
    expect(await library.completeFromFollowed(), 1);
    final done = (await library.get(late.id))!;
    expect(done.displayTitle, 'Mine too');
    expect(done.title, 'LODE 17x10 – DOCTOR DOOM en los cómics');
  });

  test('backfill completes an untagged file once, is idempotent, and does '
      'nothing while the feed is not followed', () async {
    final file = await importFile();
    expect(await library.completeFromFollowed(), 0);
    expect((await library.get(file.id))!.album, isNull);

    await follow();
    await episode();
    expect(await library.completeFromFollowed(), 1);
    final once = (await library.get(file.id))!;
    expect(once.title, 'LODE 17x10 – DOCTOR DOOM en los cómics');
    expect(once.album, 'La Órbita de Endor');
    expect(once.coverUrl, isNotNull);

    final rows = await db.select(db.localFiles).get();
    expect(await library.completeFromFollowed(), 0);
    expect(await db.select(db.localFiles).get(), rows);
  });

  test(
    'backfill never overwrites a tag, and fills only what is missing',
    () async {
      final tagged = await importFile(
        bytes: Uint8List.fromList([
          ...id3Tag([
            id3Frame('TIT2', id3Text('Tag title')),
            id3Frame('TALB', id3Text('Tag album')),
          ]),
          ..._mpegFrames(),
        ]),
      );
      await follow();
      await episode();
      expect(await library.completeFromFollowed(), 1);
      final file = (await library.get(tagged.id))!;
      expect(file.title, 'Tag title');
      expect(file.album, 'Tag album');
      expect(file.artist, 'La Órbita de Endor');
      expect(file.coverUrl, isNotNull);
    },
  );

  test('nothing is synced and no feed data changes', () async {
    await follow();
    await episode();
    final podcasts = await db.select(db.podcasts).get();
    final episodes = await db.select(db.episodes).get();
    final outbox = await db.select(db.syncOutbox).get();
    final file = await importFile();
    await library.completeFromFollowed();
    await library.rename(file.id, 'x');
    expect(await db.select(db.syncOutbox).get(), outbox);
    expect(await db.select(db.podcasts).get(), podcasts);
    expect(await db.select(db.episodes).get(), episodes);
  });

  test('delete of a file with a matched cover removes its copy', () async {
    await follow();
    await episode();
    final file = await importFile();
    await library.delete(file.id);
    expect(await library.get(file.id), isNull);
    expect(File(file.path).existsSync(), isFalse);
    await library.removeStrays();
  });

  test('delete never unlinks a stored cover value that is not a generated '
      'file name', () async {
    final victim = File('${scratch.path}/victim.txt')..writeAsStringSync('x');
    final file = await importFile();
    for (final odd in [
      '../victim.txt',
      '/etc/hosts',
      'https:///x.jpg',
      'a:b',
    ]) {
      await db.customStatement(
        'UPDATE local_files SET cover_file_name = ? WHERE id = ?',
        [odd, file.id],
      );
      final read = (await library.get(file.id))!;
      expect(read.coverPath, isNull, reason: odd);
      expect(read.coverUrl, isNull, reason: odd);
    }
    await library.delete(file.id);
    expect(victim.existsSync(), isTrue);
  });
}

Future<LocalFile> _importBeforeFollow(
  AppDatabase db,
  DriftLocalFileLibrary library,
  Directory scratch,
) {
  final source = File('${scratch.path}/tmp2.mp3')
    ..writeAsBytesSync(_mpegFrames());
  return library.import(source.path, originalName: 'x-ivoox777777.mp3');
}
