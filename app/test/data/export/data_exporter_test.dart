import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/export/archive_data_exporter.dart';
import 'package:blackholecast/data/transcripts/generated_transcript_store.dart';
import 'package:blackholecast/data/transcripts/webvtt_writer.dart';
import 'package:blackholecast/domain/data_export.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late Directory scratch;
  late GeneratedTranscriptStore store;
  late ArchiveDataExporter exporter;

  final now = DateTime.utc(2026, 12, 7, 9, 30);
  final t1 = DateTime.utc(2026, 11, 1, 10, 0, 0, 123);
  final t2 = DateTime.utc(2026, 11, 2, 11);
  const feed = 'https://a.example.com/feed';
  const privateFeed = 'https://b.example.com/feed?token=PRIVATE-FEED-TOKEN';
  // Values that live in the keychain, the account store or device-only rows:
  // none may reach the archive.
  const private = [
    'PRIVATE-FEED-PASSWORD',
    'ACCOUNT-TOKEN-VALUE',
    'sync-cursor-value',
    'device-id-value',
    'etag-local',
  ];

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    scratch = await Directory.systemTemp.createTemp('export_test');
    store = GeneratedTranscriptStore(
      directory: () async => Directory('${scratch.path}/transcripts'),
    );
    exporter = ArchiveDataExporter(
      db: db,
      transcripts: store,
      tempDirectory: () async =>
          Directory('${scratch.path}/tmp')..createSync(recursive: true),
      clock: () => now,
    );
  });
  tearDown(() async {
    await db.close();
    await scratch.delete(recursive: true);
  });

  Future<Archive> run({void Function(DataExportProgress)? onProgress}) async {
    final out = await exporter.export(onProgress: onProgress);
    expect(out.fileName, 'blackholecast-export-2026-12-07.zip');
    return ZipDecoder().decodeBytes(out.bytes);
  }

  String text(Archive a, String name) =>
      utf8.decode(a.findFile(name)!.content as List<int>);
  Map<String, Object?> json(Archive a, String name) =>
      jsonDecode(text(a, name)) as Map<String, Object?>;
  List<Map<String, Object?>> list(Archive a, String file, String key) =>
      (json(a, file)[key] as List).cast<Map<String, Object?>>();

  Future<void> seed() async {
    Future<void> podcast(
      String url,
      String title,
      DateTime updated,
      String device, {
      bool removed = false,
      bool credentials = false,
      String? etag,
    }) => db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: url,
            title: title,
            type: 'episodic',
            addedAt: t1,
            updatedAt: updated,
            deviceId: device,
            removed: Value(removed),
            usesCredentials: Value(credentials),
            etag: Value(etag),
          ),
        );
    await podcast(feed, 'Alpha', t1, 'dev-a');
    await podcast(
      privateFeed,
      'Private',
      t1,
      'dev-a',
      credentials: true,
      etag: 'etag-local',
    );
    await podcast(
      'https://gone.example.com/feed',
      'Gone',
      t2,
      'dev-b',
      removed: true,
    );
    await db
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
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feed,
            guid: 'ep-1',
            positionMs: const Value(61500),
            played: const Value(true),
            playedAt: Value(t1),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.episodeArchive)
        .insert(
          EpisodeArchiveCompanion.insert(
            feedUrl: feed,
            guid: 'ep-2',
            updatedAt: t2,
            deviceId: 'dev-b',
          ),
        );
    await db
        .into(db.listeningHistory)
        .insert(
          ListeningHistoryCompanion.insert(
            feedUrl: feed,
            guid: 'ep-1',
            listenedAt: t1,
            episodeTitle: 'Episode one',
            podcastTitle: 'Alpha',
            enclosureUrl: 'https://a.example.com/1.mp3',
            durationMs: const Value(3600000),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.listeningStats)
        .insert(
          ListeningStatsCompanion.insert(
            day: '2026-11-01',
            feedUrl: feed,
            deviceId: 'dev-a',
            listenedMs: const Value(120000),
            updatedAt: t2,
          ),
        );
    await db
        .into(db.bookmarks)
        .insert(
          BookmarksCompanion.insert(
            id: 'b0000000-0000-4000-8000-000000000001',
            feedUrl: feed,
            guid: 'ep-1',
            positionMs: 30000,
            note: const Value('A note, with "quotes" and ñ'),
            createdAt: t1,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.queueItems)
        .insert(
          QueueItemsCompanion.insert(
            feedUrl: feed,
            guid: 'ep-2',
            position: 0,
            addedAt: t1,
          ),
        );
    await db
        .into(db.queueMeta)
        .insert(
          QueueMetaCompanion.insert(
            id: const Value(1),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.smartLists)
        .insert(
          SmartListsCompanion.insert(
            id: 'c0000000-0000-4000-8000-000000000001',
            name: 'Short ones',
            colour: 'sky',
            definitionJson: jsonEncode({'filter': 'unplayed'}),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.folders)
        .insert(
          FoldersCompanion.insert(
            id: 'd0000000-0000-4000-8000-000000000001',
            name: 'News',
            colour: 'sky',
            icon: 'news',
            position: 0,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.podcastFolders)
        .insert(
          PodcastFoldersCompanion.insert(
            feedUrl: feed,
            folderId: const Value('d0000000-0000-4000-8000-000000000001'),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    Future<void> setting(String key, String value) => db
        .into(db.settings)
        .insert(SettingsCompanion.insert(key: key, value: value));
    await setting(SyncedSettings.speed, '1.5');
    await db
        .into(db.settingStamps)
        .insert(
          SettingStampsCompanion.insert(
            key: SyncedSettings.speed,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await setting(SyncKeys.cursor, private[2]);
    await setting(AppDatabase.deviceIdKey, private[3]);
    await setting(LocalSettings.themeMode, 'dark');
    await db
        .into(db.podcastPlaybackSettings)
        .insert(
          PodcastPlaybackSettingsCompanion.insert(
            feedUrl: feed,
            speed: const Value(1.25),
            skipIntroSeconds: const Value(30),
            autoTranscribe: const Value('always'),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
  }

  Future<void> seedTranscript(String guid, String cue) async {
    final vtt = utf8.encode(
      encodeWebVtt([
        TranscriptSegment(
          start: Duration.zero,
          end: const Duration(seconds: 2),
          text: cue,
        ),
      ]),
    );
    await store.write(
      Uri.parse(feed),
      guid,
      Uint8List.fromList(vtt),
      language: 'en',
    );
    await db
        .into(db.generatedTranscripts)
        .insert(
          GeneratedTranscriptsCompanion.insert(
            id: generatedTranscriptId(Uri.parse(feed), guid),
            feedUrl: feed,
            guid: guid,
            language: const Value('en'),
            model: const Value('base'),
            size: vtt.length,
            sha256: transcriptSha256(vtt),
            createdAt: t1,
            updatedAt: t2,
            deviceId: 'dev-a',
            downloaded: const Value(true),
          ),
        );
  }

  test('writes every documented file, each JSON with formatVersion', () async {
    await seed();
    await seedTranscript('ep-1', 'Hello world');
    final a = await run();
    final names = a.files.where((f) => f.isFile).map((f) => f.name).toSet();
    expect(
      names,
      containsAll([
        'README.md',
        'subscriptions.opml',
        'subscriptions.json',
        'episodes.json',
        'history.json',
        'stats.json',
        'bookmarks.json',
        'queue.json',
        'lists.json',
        'folders.json',
        'settings.json',
        'radio.json',
        'transcripts/index.json',
      ]),
    );
    for (final name in names.where((n) => n.endsWith('.json'))) {
      final doc = json(a, name);
      expect(doc['formatVersion'], exportFormatVersion, reason: name);
      expect(doc['exportedAt'], '2026-12-07T09:30:00.000Z', reason: name);
    }
    final readme = text(a, 'README.md');
    expect(readme, contains('formatVersion'));
    expect(readme, contains('formatVersion: $exportFormatVersion'));
    for (final f in [
      'subscriptions.opml',
      'episodes.json',
      'history.json',
      'stats.json',
      'bookmarks.json',
      'queue.json',
      'lists.json',
      'folders.json',
      'settings.json',
      'radio.json',
      'transcripts/',
      'milliseconds',
      'UTC',
      'NOT included',
    ]) {
      expect(readme, contains(f), reason: f);
    }
  });

  test(
    'subscriptions: OPML has the active ones, JSON keeps tombstones',
    () async {
      await seed();
      final a = await run();
      final opml = text(a, 'subscriptions.opml');
      expect(opml, contains('xmlUrl="$feed"'));
      expect(opml, isNot(contains('gone.example.com')));
      final subs = list(a, 'subscriptions.json', 'subscriptions');
      expect(subs.map((s) => s['feedUrl']).toSet(), {
        feed,
        privateFeed,
        'https://gone.example.com/feed',
      });
      expect(subs.firstWhere((s) => s['feedUrl'] == feed), {
        'feedUrl': feed,
        'title': 'Alpha',
        'addedAt': '2026-11-01T10:00:00.123Z',
        'removed': false,
        'updatedAt': '2026-11-01T10:00:00.123Z',
        'deviceId': 'dev-a',
      });
      expect(subs.firstWhere((s) => s['title'] == 'Gone')['removed'], true);
    },
  );

  test('episodes: state and archive per (feedUrl, guid) with stamps', () async {
    await seed();
    final a = await run();
    final eps = list(a, 'episodes.json', 'episodes');
    expect(eps.length, 2);
    expect(eps.firstWhere((e) => e['guid'] == 'ep-1'), {
      'feedUrl': feed,
      'guid': 'ep-1',
      'title': 'Episode one',
      'played': true,
      'playedAt': '2026-11-01T10:00:00.123Z',
      'positionMs': 61500,
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
      'archived': null,
      'archivedUpdatedAt': null,
      'archivedDeviceId': null,
    });
    expect(eps.firstWhere((e) => e['guid'] == 'ep-2'), {
      'feedUrl': feed,
      'guid': 'ep-2',
      'title': null,
      'played': false,
      'playedAt': null,
      'positionMs': 0,
      'updatedAt': null,
      'deviceId': null,
      'archived': true,
      'archivedUpdatedAt': '2026-11-02T11:00:00.000Z',
      'archivedDeviceId': 'dev-b',
    });
  });

  test('history, stats, bookmarks, queue, lists, folders, settings', () async {
    await seed();
    final a = await run();
    expect(list(a, 'history.json', 'history').single, {
      'feedUrl': feed,
      'guid': 'ep-1',
      'listenedAt': '2026-11-01T10:00:00.123Z',
      'episodeTitle': 'Episode one',
      'podcastTitle': 'Alpha',
      'imageUrl': '',
      'enclosureUrl': 'https://a.example.com/1.mp3',
      'durationMs': 3600000,
      'publishedAt': null,
      'removed': false,
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
    });
    expect(list(a, 'stats.json', 'stats').single, {
      'day': '2026-11-01',
      'feedUrl': feed,
      'deviceId': 'dev-a',
      'listenedMs': 120000,
      'speedSavedMs': 0,
      'skipSavedMs': 0,
      'trimSavedMs': 0,
      'updatedAt': '2026-11-02T11:00:00.000Z',
    });
    expect(list(a, 'bookmarks.json', 'bookmarks').single, {
      'id': 'b0000000-0000-4000-8000-000000000001',
      'feedUrl': feed,
      'guid': 'ep-1',
      'positionMs': 30000,
      'note': 'A note, with "quotes" and ñ',
      'createdAt': '2026-11-01T10:00:00.123Z',
      'removed': false,
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
    });
    final queue = json(a, 'queue.json');
    expect(queue['updatedAt'], '2026-11-02T11:00:00.000Z');
    expect(queue['deviceId'], 'dev-a');
    expect(list(a, 'queue.json', 'items').single, {
      'feedUrl': feed,
      'guid': 'ep-2',
      'position': 0,
      'addedAt': '2026-11-01T10:00:00.123Z',
    });
    expect(list(a, 'lists.json', 'lists').single, {
      'id': 'c0000000-0000-4000-8000-000000000001',
      'name': 'Short ones',
      'colour': 'sky',
      'definition': {'filter': 'unplayed'},
      'removed': false,
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
    });
    expect(list(a, 'folders.json', 'folders').single, {
      'id': 'd0000000-0000-4000-8000-000000000001',
      'name': 'News',
      'colour': 'sky',
      'icon': 'news',
      'position': 0,
      'removed': false,
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
    });
    expect(list(a, 'folders.json', 'podcastFolders').single, {
      'feedUrl': feed,
      'folderId': 'd0000000-0000-4000-8000-000000000001',
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
    });
    expect(list(a, 'settings.json', 'settings'), [
      {
        'key': 'playback_speed',
        'value': '1.5',
        'updatedAt': '2026-11-02T11:00:00.000Z',
        'deviceId': 'dev-a',
      },
    ]);
    expect(list(a, 'settings.json', 'podcastSettings').single, {
      'feedUrl': feed,
      'speed': 1.25,
      'skipIntroSeconds': 30,
      'skipOutroSeconds': 0,
      'trimLevel': null,
      'voiceBoost': null,
      'skipSponsorChapters': null,
      'autoTranscribe': 'always',
      'updatedAt': '2026-11-02T11:00:00.000Z',
      'deviceId': 'dev-a',
    });
  });

  test('no credential, token or device state is in any file', () async {
    await seed();
    final a = await run();
    final all = a.files
        .where((f) => f.isFile)
        .map((f) => text(a, f.name))
        .join('\n');
    for (final value in private) {
      expect(all, isNot(contains(value)));
    }
    expect(all, isNot(contains('theme_mode')));
    expect(all, isNot(contains('sync_cursor')));
    expect(text(a, 'README.md'), contains('credentials'));
    expect(text(a, 'README.md'), contains('token'));
  });

  test(
    'transcripts: one valid WebVTT each, indexed by feed and guid',
    () async {
      await seed();
      await seedTranscript('ep-1', 'Hello world');
      await seedTranscript('ep-2', 'Second');
      // Synced but not held by this device: nothing to write.
      await db
          .into(db.generatedTranscripts)
          .insert(
            GeneratedTranscriptsCompanion.insert(
              id: 'b' * 64,
              feedUrl: feed,
              guid: 'ep-3',
              size: 10,
              sha256: 'e' * 64,
              createdAt: t1,
              updatedAt: t2,
              deviceId: 'dev-b',
            ),
          );
      final progress = <(int, int)>[];
      final a = await run(onProgress: (p) => progress.add((p.done, p.total)));
      final index = list(a, 'transcripts/index.json', 'transcripts');
      expect(index.length, 2);
      final first = index.firstWhere((e) => e['guid'] == 'ep-1');
      expect(first, {
        'file':
            'transcripts/${generatedTranscriptId(Uri.parse(feed), 'ep-1')}.vtt',
        'feedUrl': feed,
        'guid': 'ep-1',
        'language': 'en',
        'model': 'base',
        'size': first['size'],
        'sha256': isA<String>(),
        'createdAt': '2026-11-01T10:00:00.123Z',
        'updatedAt': '2026-11-02T11:00:00.000Z',
        'deviceId': 'dev-a',
      });
      for (final e in index) {
        final vtt = text(a, e['file']! as String);
        expect(vtt, startsWith('WEBVTT'));
        expect(vtt, contains('-->'));
        expect(e['size'], utf8.encode(vtt).length);
        expect(e['sha256'], transcriptSha256(utf8.encode(vtt)));
      }
      expect(text(a, first['file']! as String), contains('Hello world'));
      expect(progress.last, (2, 2));
    },
  );

  test('an empty library exports a valid ZIP', () async {
    final a = await run();
    expect(a.findFile('README.md'), isNotNull);
    expect(text(a, 'subscriptions.opml'), contains('<opml'));
    expect(list(a, 'episodes.json', 'episodes'), isEmpty);
    expect(list(a, 'queue.json', 'items'), isEmpty);
    expect(json(a, 'queue.json')['updatedAt'], isNull);
    expect(list(a, 'settings.json', 'settings'), isEmpty);
    expect(list(a, 'transcripts/index.json', 'transcripts'), isEmpty);
  });

  test('a large library and large transcripts export and round-trip', () async {
    await db.batch((b) {
      b.insertAll(db.episodeStates, [
        for (var i = 0; i < 5000; i++)
          EpisodeStatesCompanion.insert(
            feedUrl: feed,
            guid: 'ep-$i',
            positionMs: Value(i * 1000),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
      ]);
    });
    final cue = 'word ' * 20;
    for (var n = 0; n < 8; n++) {
      final vtt = utf8.encode(
        encodeWebVtt([
          for (var i = 0; i < 12000; i++)
            TranscriptSegment(
              start: Duration(seconds: i),
              end: Duration(seconds: i + 1),
              text: '$cue$i',
            ),
        ]),
      );
      await store.write(Uri.parse(feed), 'big-$n', Uint8List.fromList(vtt));
      await db
          .into(db.generatedTranscripts)
          .insert(
            GeneratedTranscriptsCompanion.insert(
              id: generatedTranscriptId(Uri.parse(feed), 'big-$n'),
              feedUrl: feed,
              guid: 'big-$n',
              size: vtt.length,
              sha256: transcriptSha256(vtt),
              createdAt: t1,
              updatedAt: t2,
              deviceId: 'dev-a',
              downloaded: const Value(true),
            ),
          );
    }
    final out = await exporter.export();
    final a = ZipDecoder().decodeBytes(out.bytes);
    expect(list(a, 'episodes.json', 'episodes').length, 5000);
    expect(list(a, 'transcripts/index.json', 'transcripts').length, 8);
    final vtts = a.files.where((f) => f.name.endsWith('.vtt')).toList();
    expect(vtts.length, 8);
    expect(vtts.every((f) => f.size > 1000000), isTrue);
    // Compressed: far smaller than the transcripts alone.
    expect(
      out.bytes.length,
      lessThan(vtts.fold<int>(0, (n, f) => n + f.size) ~/ 2),
    );
  });

  Future<void> seedRow(
    String guid,
    List<int> rowBytes, {
    required bool downloaded,
  }) => db
      .into(db.generatedTranscripts)
      .insert(
        GeneratedTranscriptsCompanion.insert(
          id: generatedTranscriptId(Uri.parse(feed), guid),
          feedUrl: feed,
          guid: guid,
          size: rowBytes.length,
          sha256: transcriptSha256(rowBytes),
          createdAt: t1,
          updatedAt: t2,
          deviceId: 'dev-a',
          downloaded: Value(downloaded),
        ),
      );

  Uint8List vttOf(String cue) => Uint8List.fromList(
    utf8.encode(
      encodeWebVtt([
        TranscriptSegment(
          start: Duration.zero,
          end: const Duration(seconds: 2),
          text: cue,
        ),
      ]),
    ),
  );

  test('the index describes exactly the bytes archived: a row newer than the '
      'file on disk (replacement pending) is left out', () async {
    await seedTranscript('ep-1', 'kept');
    // A newer row (downloaded false) over the old file of the same episode.
    await store.write(Uri.parse(feed), 'ep-2', vttOf('old text'));
    await seedRow('ep-2', vttOf('new text'), downloaded: false);
    // downloaded says true but the file is not what the row hashes.
    await store.write(Uri.parse(feed), 'ep-3', vttOf('old three'));
    await seedRow('ep-3', vttOf('new three'), downloaded: true);

    final a = await run();

    final index = list(a, 'transcripts/index.json', 'transcripts');
    expect(index.map((e) => e['guid']), ['ep-1']);
    expect(a.files.where((f) => f.name.endsWith('.vtt')), hasLength(1));
    for (final e in index) {
      final bytes = a.findFile(e['file']! as String)!.content as List<int>;
      expect(e['sha256'], transcriptSha256(bytes));
      expect(e['size'], bytes.length);
    }
  });

  test('export excludes explicit userinfo from every URL but the feed URLs, '
      'and the feed URLs of this app never carry any', () async {
    const secret = 'PASSWORD-SENTINEL';
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feed,
            title: 'Alpha',
            type: 'episodic',
            link: const Value(
              'https://user:$secret@site.example.com/show?x=1#f',
            ),
            addedAt: t1,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.listeningHistory)
        .insert(
          ListeningHistoryCompanion.insert(
            feedUrl: feed,
            guid: 'ep-1',
            listenedAt: t1,
            episodeTitle: 'E',
            podcastTitle: 'P',
            imageUrl: const Value(
              'https://u:$secret@img.example.com/c.jpg?s=1',
            ),
            enclosureUrl: 'https://user:$secret@cdn.example.com/a.mp3?t=2',
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );

    final a = await run();

    final all = a.files
        .where((f) => f.isFile)
        .map((f) => text(a, f.name))
        .join('\n');
    expect(all, isNot(contains(secret)));
    final h = list(a, 'history.json', 'history').single;
    expect(h['enclosureUrl'], 'https://cdn.example.com/a.mp3?t=2');
    expect(h['imageUrl'], 'https://img.example.com/c.jpg?s=1');
    expect(
      text(a, 'subscriptions.opml'),
      contains('https://site.example.com/show?x=1'),
    );
  });

  test('S5: a GUID that embeds a password is exported as an opaque marker, the '
      'same in every file, and the local identity is untouched', () async {
    const secret = 'GUID-PASSWORD';
    const raw = 'https://user:$secret@cdn.example.com/a.mp3';
    await db
        .into(db.podcasts)
        .insert(
          PodcastsCompanion.insert(
            feedUrl: feed,
            title: 'Alpha',
            type: 'episodic',
            addedAt: t1,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feed,
            guid: raw,
            positionMs: const Value(5),
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.episodeStates)
        .insert(
          EpisodeStatesCompanion.insert(
            feedUrl: feed,
            guid: 'plain-guid',
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.episodeArchive)
        .insert(
          EpisodeArchiveCompanion.insert(
            feedUrl: feed,
            guid: raw,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.listeningHistory)
        .insert(
          ListeningHistoryCompanion.insert(
            feedUrl: feed,
            guid: raw,
            listenedAt: t1,
            episodeTitle: 'E',
            podcastTitle: 'Alpha',
            enclosureUrl: raw,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.bookmarks)
        .insert(
          BookmarksCompanion.insert(
            id: 'b0000000-0000-4000-8000-000000000009',
            feedUrl: feed,
            guid: raw,
            positionMs: 1,
            createdAt: t1,
            updatedAt: t2,
            deviceId: 'dev-a',
          ),
        );
    await db
        .into(db.queueItems)
        .insert(
          QueueItemsCompanion.insert(
            feedUrl: feed,
            guid: raw,
            position: 0,
            addedAt: t1,
          ),
        );
    final vtt = vttOf('secret episode');
    await store.write(Uri.parse(feed), raw, vtt);
    await db
        .into(db.generatedTranscripts)
        .insert(
          GeneratedTranscriptsCompanion.insert(
            id: generatedTranscriptId(Uri.parse(feed), raw),
            feedUrl: feed,
            guid: raw,
            size: vtt.length,
            sha256: transcriptSha256(vtt),
            createdAt: t1,
            updatedAt: t2,
            deviceId: 'dev-a',
            downloaded: const Value(true),
          ),
        );

    final out = await exporter.export();

    final a = ZipDecoder().decodeBytes(out.bytes);
    String all(Archive z) => z.files
        .map(
          (f) => f.isFile
              ? '${f.name}${utf8.decode(f.content as List<int>)}'
              : f.name,
        )
        .join();
    for (final f in a.files) {
      expect(f.name, isNot(contains(secret)));
      if (f.isFile) {
        expect(utf8.decode(f.content as List<int>), isNot(contains(secret)));
      }
    }
    final guids = {
      for (final e in list(a, 'episodes.json', 'episodes')) e['guid'],
      for (final e in list(a, 'history.json', 'history')) e['guid'],
      for (final e in list(a, 'bookmarks.json', 'bookmarks')) e['guid'],
      for (final e in list(a, 'queue.json', 'items')) e['guid'],
      for (final e in list(a, 'transcripts/index.json', 'transcripts'))
        e['guid'],
    };
    // One marker for that identity, in every file, and the plain one as is.
    final marker = guids.whereType<String>().firstWhere(
      (g) => g != 'plain-guid',
    );
    expect(guids, {marker, 'plain-guid'});
    expect(marker, matches(RegExp(r'^redacted:[0-9a-f]{32}$')));
    // It reveals nothing: not the URL, not a hash of the GUID.
    expect(marker, isNot(contains('cdn.example.com')));
    expect(
      all(a),
      isNot(contains(sha256.convert(utf8.encode(raw)).toString())),
    );
    expect(
      list(a, 'transcripts/index.json', 'transcripts').single['file'],
      'transcripts/${generatedTranscriptId(Uri.parse(feed), marker)}.vtt',
    );
    // The local identity is untouched.
    expect(
      (await db.select(db.episodeStates).get()).map((s) => s.guid),
      containsAll([raw, 'plain-guid']),
    );
    expect((await db.select(db.queueItems).getSingle()).guid, raw);
    // One affected episode of Alpha, never the GUID.
    expect(out.redactions, hasLength(1));
    expect(out.redactions.single.podcast, 'Alpha');
    expect(out.redactions.single.episodes, 1);
  });

  test(
    'S5: an omitted stale transcript does not count as a redaction',
    () async {
      const raw = 'https://user:GUID-PASSWORD@cdn.example.com/a.mp3';
      await store.write(Uri.parse(feed), raw, vttOf('old'));
      await db
          .into(db.generatedTranscripts)
          .insert(
            GeneratedTranscriptsCompanion.insert(
              id: generatedTranscriptId(Uri.parse(feed), raw),
              feedUrl: feed,
              guid: raw,
              size: 3,
              sha256: transcriptSha256(vttOf('new')),
              createdAt: t1,
              updatedAt: t2,
              deviceId: 'dev-a',
              downloaded: const Value(true),
            ),
          );
      final out = await exporter.export();
      expect(out.redactions, isEmpty);
      final a = ZipDecoder().decodeBytes(out.bytes);
      expect(list(a, 'transcripts/index.json', 'transcripts'), isEmpty);
    },
  );

  test('leaves no temporary file behind', () async {
    await seed();
    await run();
    expect(Directory('${scratch.path}/tmp').listSync(), isEmpty);
  });
}
