import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/id3_builder.dart';

const stem = 'lode17x10doctordoomcomics-orbitadeendor-ivoox185319262';
const guid = 'https://www.ivoox.com/185319262';
const enclosure =
    'https://www.ivoox.com/lode-17x10-doctor-doom-comics_mf_185319262_feed_1.mp3?d=1797251806';
const realFeed = 'https://feeds.ivoox.com/feed_fg_f113302_filtro_1.xml';
const realTitle = 'LODE 17x10 – DOCTOR DOOM en los cómics';
const realPodcast = 'La Órbita de Endor';
const cover = 'https://img.example.com/t10.jpg';

void main() {
  late AppDatabase db;
  late Directory scratch;
  late DriftLocalFileLibrary library;
  late DriftPodcastRepository podcasts;
  late Map<String, String> feeds;
  late List<Uri> requests;
  late DateTime clock;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    scratch = Directory.systemTemp.createTempSync('verifier_t10_');
    library = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${scratch.path}/my_files'),
    );
    feeds = {};
    requests = [];
    clock = DateTime.utc(2026, 12, 19);
    podcasts = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            feeds[request.url.toString()]!,
            200,
            headers: {'content-type': 'application/rss+xml; charset=utf-8'},
          );
        }),
        userAgent: 'test',
      ),
      clock: () => clock,
    );
  });

  tearDown(() async {
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  Future<void> follow({
    String feed = realFeed,
    String show = realPodcast,
    String title = realTitle,
    String itemGuid = guid,
    String audio = enclosure,
    String image = cover,
  }) async {
    clock = clock.add(const Duration(days: 1));
    feeds[feed] =
        '''
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel><title>$show</title><image><url>$cover</url></image>
<item><title>$title</title><guid>$itemGuid</guid>
<itunes:image href="$image"/>
<enclosure url="$audio" type="audio/mpeg" length="258350492"/>
</item></channel></rss>
''';
    await podcasts.subscribe(Uri.parse(feed));
  }

  Future<LocalFile> add({
    String name = '$stem.mp3',
    String? tagTitle,
    bool embedded = false,
  }) {
    final path = '${scratch.path}/audio.mp3';
    File(path).writeAsBytesSync([
      ...id3Tag([
        id3Frame('COMM', [
          3,
          ...'eng'.codeUnits,
          0,
          ...'cue points'.codeUnits,
        ], major: 4),
        if (tagTitle != null) id3Frame('TIT2', id3Text(tagTitle), major: 4),
        if (embedded)
          id3Frame('APIC', [
            0,
            ...'image/png'.codeUnits,
            0,
            3,
            0,
            1,
            2,
            3,
            4,
          ], major: 4),
      ], major: 4),
      for (var i = 0; i < 8; i++) ...[
        0xff,
        0xfb,
        0x90,
        0x00,
        ...List.filled(413, 0),
      ],
    ]);
    return library.import(path, originalName: name);
  }

  // Keep the baseline-safe tests compilable before this API existed.
  Future<int> backfill() async {
    final dynamic candidate = library;
    final int changed = await candidate.completeFromFollowed();
    return changed;
  }

  test('baseline-safe: a foreign numeric GUID is not an iVoox match', () async {
    await follow(
      feed: 'https://example.com/feed',
      show: 'Unrelated',
      title: 'Unrelated episode',
      itemGuid: 'https://example.com/185319262',
      audio: 'https://example.com/audio.mp3',
    );
    expect((await add()).title, stem);
  });

  test(
    'baseline-safe: the enclosure marker uses literal underscores',
    () async {
      await follow(
        itemGuid: 'opaque-guid',
        audio: 'https://www.ivoox.com/songXmfY185319262Z.mp3',
      );
      expect((await add()).title, stem);
    },
  );

  test('baseline-safe: a 13-digit run is not truncated', () async {
    await follow(
      itemGuid: 'https://www.ivoox.com/123456789012',
      audio: 'https://www.ivoox.com/other.mp3',
    );
    expect(
      (await add(name: 'show-ivoox1234567890123.mp3')).title,
      'show-ivoox1234567890123',
    );
  });

  test(
    'parsed RSS and COMM-only audio complete without feed or export writes',
    () async {
      final file = await add();
      expect(file.title, stem);
      expect(await backfill(), 0);

      await follow();
      final feedRows = await db.select(db.podcasts).get();
      final episodeRows = await db.select(db.episodes).get();
      expect(episodeRows.single.guid, guid);
      expect(episodeRows.single.enclosureUrl, enclosure);
      final outbox = await db.select(db.syncOutbox).get();
      final export = await buildExportDocuments(db, clock);
      final requestCount = requests.length;

      expect(await backfill(), 1);
      expect(await backfill(), 0);
      final done = (await library.get(file.id))!;
      expect(
        (done.title, done.artist, done.album),
        (realTitle, realPodcast, realPodcast),
      );
      expect(done.episode.imageUrl, Uri.parse(cover));
      expect(done.coverPath, isNull);

      await library.rename(done.id, 'Mine');
      final embedded = await add(embedded: true);
      expect(embedded.id, isNot(done.id));
      expect(embedded.episode.imageUrl!.scheme, 'file');
      expect(File(embedded.coverPath!).existsSync(), isTrue);
      expect((await library.get(done.id))!.displayTitle, 'Mine');
      await library.removeStrays();
      await library.delete(done.id);
      expect(File(done.path).existsSync(), isFalse);
      expect(File(embedded.coverPath!).existsSync(), isTrue);
      expect(requests, hasLength(requestCount));
      expect(await db.select(db.podcasts).get(), feedRows);
      expect(await db.select(db.episodes).get(), episodeRows);
      expect(await db.select(db.syncOutbox).get(), outbox);
      expect(await buildExportDocuments(db, clock), export);
    },
  );

  test('a malformed HTTP image is not interpreted as a local cover', () async {
    await follow(image: 'https:cover.jpg');
    final file = await add();
    expect(file.coverPath, isNull);
    expect(file.episode.imageUrl, Uri.parse(cover));
  });

  test(
    'a title tag equal to the stem survives backfill and clearing rename',
    () async {
      final file = await add(tagTitle: stem);
      await library.rename(file.id, 'Mine');
      await follow();
      expect(await backfill(), 1);
      expect((await library.get(file.id))!.displayTitle, 'Mine');
      await library.rename(file.id, null);
      final done = (await library.get(file.id))!;
      expect(done.displayTitle, stem);
      expect(done.artist, realPodcast);
    },
  );

  test(
    'the oldest matching live subscription wins, not a removed row',
    () async {
      await follow();
      await follow(
        feed: 'https://mirror.example.com/feed',
        show: 'Mirror',
        itemGuid: 'opaque-mirror-guid',
      );
      expect((await add()).album, realPodcast);
      await podcasts.unsubscribe(Uri.parse(realFeed));
      expect((await add()).album, 'Mirror');
    },
  );

  test('recheck T10: a legacy hostless URL never becomes a path', () async {
    final file = await add();
    await db.customStatement(
      'UPDATE local_files SET cover_file_name = ? WHERE id = ?',
      ['https:///cover.jpg', file.id],
    );
    expect((await library.get(file.id))!.coverPath, isNull);
  });

  test(
    'recheck T10: backfill does not replace an already completed title',
    () async {
      await follow();
      final file = await add();
      expect(file.title, realTitle);
      await db.customStatement('UPDATE episodes SET title = ? WHERE guid = ?', [
        'Corrected feed title',
        guid,
      ]);
      expect(await backfill(), 0);
      expect((await library.get(file.id))!.title, realTitle);
    },
  );
}
