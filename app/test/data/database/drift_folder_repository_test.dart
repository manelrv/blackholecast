import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_folder_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftFolderRepository folders;
  late DateTime now;
  final feedA = Uri.parse('https://a.example.com/feed');
  final feedB = Uri.parse('https://b.example.com/feed');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime.utc(2026, 5, 1, 8);
    folders = DriftFolderRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  /// The stamp is the clock reading, or a few milliseconds after it when
  /// earlier stamps of this installation are as recent.
  bool stampedAt(DateTime stamp) {
    final late = stamp.difference(now).inMilliseconds;
    return late >= 0 && late < 100;
  }

  Future<void> clearOutbox() => db.delete(db.syncOutbox).go();

  Future<List<Folder>> all() => folders.watchAll().first;

  Future<Folder> make([String name = 'News']) => folders.create(
    name: name,
    colour: SmartListColour.sage,
    icon: FolderIcon.news,
  );

  Future<Map<String, String>> members() => folders.watchMemberships().first;

  test('nothing stored: empty, nothing queued', () async {
    expect(await all(), isEmpty);
    expect(await members(), isEmpty);
    expect(await outbox(), isEmpty);
    expect(await folders.get('3f2504e0-4f89-41d3-9a0c-0305e82c3301'), isNull);
  });

  test('create stores the folder with a stamp and queues it', () async {
    final folder = await make('  News  ');
    expect(folder.id, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(folder.name, 'News');
    expect(folder.position, 0);
    expect(await all(), [folder]);
    expect(await folders.get(folder.id), folder);
    final row = await db.select(db.folders).getSingle();
    expect(row.colour, 'sage');
    expect(row.icon, 'news');
    expect(row.removed, isFalse);
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(row.deviceId, await db.deviceId());
    expect(await outbox(), {(SyncKind.folder, folder.id)});
  });

  test('new folders go last; the list is ordered by position', () async {
    final a = await make('Zed');
    final b = await make('Alpha');
    final c = await make('Mid');
    expect([b.position, c.position], [1, 2]);
    expect((await all()).map((f) => f.id), [a.id, b.id, c.id]);
  });

  test('equal positions are ordered by name then id', () async {
    final a = await make('B');
    final b = await make('A');
    await db
        .update(db.folders)
        .write(const FoldersCompanion(position: Value(0)));
    expect((await all()).map((f) => f.id), [b.id, a.id]);
  });

  test('create refuses invalid input as given: nothing stored', () async {
    for (final name in ['', '   ', 'x' * 41, 'a\u0000b']) {
      await expectLater(
        folders.create(
          name: name,
          colour: SmartListColour.mist,
          icon: FolderIcon.folder,
        ),
        throwsA(
          isA<InvalidFolderException>().having((e) => e.issues, 'issues', {
            FolderIssue.name,
          }),
        ),
        reason: name,
      );
    }
    expect(await db.select(db.folders).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('update changes name, colour and icon, stamps and queues', () async {
    final folder = await make();
    await clearOutbox();
    now = now.add(const Duration(minutes: 1));
    await folders.update(
      folder.copyWith(
        name: ' Tech ',
        colour: SmartListColour.rose,
        icon: FolderIcon.tech,
      ),
    );
    final got = (await folders.get(folder.id))!;
    expect(got.name, 'Tech');
    expect(got.colour, SmartListColour.rose);
    expect(got.icon, FolderIcon.tech);
    expect(got.position, folder.position);
    final row = await db.select(db.folders).getSingle();
    expect(row.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(await outbox(), {(SyncKind.folder, folder.id)});
  });

  test('update refuses invalid input: stored folder unchanged', () async {
    final folder = await make();
    await clearOutbox();
    await expectLater(
      folders.update(folder.copyWith(name: '')),
      throwsA(isA<InvalidFolderException>()),
    );
    expect(await folders.get(folder.id), folder);
    expect(await outbox(), isEmpty);
  });

  test(
    'update with no change, an unknown or deleted id changes nothing',
    () async {
      final folder = await make();
      await clearOutbox();
      final before = await db.select(db.folders).getSingle();
      await folders.update(folder);
      await folders.update(
        Folder(
          id: '3f2504e0-4f89-41d3-9a0c-0305e82c3301',
          name: 'X',
          colour: SmartListColour.mist,
          icon: FolderIcon.folder,
          position: 0,
        ),
      );
      expect(await db.select(db.folders).getSingle(), before);
      expect(await outbox(), isEmpty);
    },
  );

  test('move swaps with the neighbour and renumbers', () async {
    final a = await make('A');
    final b = await make('B');
    final c = await make('C');
    await clearOutbox();
    await folders.move(c.id, -1);
    expect((await all()).map((f) => f.id), [a.id, c.id, b.id]);
    expect((await all()).map((f) => f.position), [0, 1, 2]);
    expect(await outbox(), {(SyncKind.folder, b.id), (SyncKind.folder, c.id)});
    await clearOutbox();
    await folders.move(a.id, 1);
    expect((await all()).map((f) => f.id), [c.id, a.id, b.id]);
  });

  test('move past either end or of an unknown id changes nothing', () async {
    final a = await make('A');
    final b = await make('B');
    await clearOutbox();
    await folders.move(a.id, -1);
    await folders.move(b.id, 1);
    await folders.move('3f2504e0-4f89-41d3-9a0c-0305e82c3301', 1);
    expect((await all()).map((f) => f.id), [a.id, b.id]);
    expect(await outbox(), isEmpty);
  });

  test('setFolder stores the normalized membership and queues it', () async {
    final folder = await make();
    await clearOutbox();
    await folders.setFolder(
      Uri.parse('HTTPS://A.Example.com:443/feed#x'),
      folder.id,
    );
    expect(await members(), {'https://a.example.com/feed': folder.id});
    final row = await db.select(db.podcastFolders).getSingle();
    expect(row.feedUrl, 'https://a.example.com/feed');
    expect(row.folderId, folder.id);
    expect(stampedAt(row.updatedAt), isTrue);
    expect(row.deviceId, await db.deviceId());
    expect(await outbox(), {
      (SyncKind.podcastFolder, 'https://a.example.com/feed'),
    });
  });

  test('moving a podcast never touches either folder', () async {
    final a = await make('A');
    final b = await make('B');
    await folders.setFolder(feedA, a.id);
    final before = await db.select(db.folders).get();
    await clearOutbox();
    await folders.setFolder(feedA, b.id);
    expect(await members(), {feedA.toString(): b.id});
    expect(await db.select(db.folders).get(), before);
    expect(await outbox(), {(SyncKind.podcastFolder, feedA.toString())});
  });

  test('taking a podcast out stores a null membership', () async {
    final folder = await make();
    await folders.setFolder(feedA, folder.id);
    await clearOutbox();
    await folders.setFolder(feedA, null);
    expect(await members(), isEmpty);
    expect((await db.select(db.podcastFolders).getSingle()).folderId, isNull);
    expect(await outbox(), {(SyncKind.podcastFolder, feedA.toString())});
  });

  test('setFolder with no change writes nothing', () async {
    final folder = await make();
    await folders.setFolder(feedA, null); // loose, no row
    expect(await db.select(db.podcastFolders).get(), isEmpty);
    await folders.setFolder(feedA, folder.id);
    await clearOutbox();
    final before = await db.select(db.podcastFolders).getSingle();
    now = now.add(const Duration(minutes: 1));
    await folders.setFolder(feedA, folder.id);
    expect(await db.select(db.podcastFolders).getSingle(), before);
    expect(await outbox(), isEmpty);
  });

  test('setFolder refuses invalid input: nothing stored or queued', () async {
    final folder = await make();
    await clearOutbox();
    await expectLater(
      folders.setFolder(Uri.parse('https://u:p@a.example.com/f'), folder.id),
      throwsA(
        isA<InvalidFolderException>().having((e) => e.issues, 'issues', {
          FolderIssue.feedUrl,
        }),
      ),
    );
    await expectLater(
      folders.setFolder(Uri.parse('ftp://a.example.com/f'), folder.id),
      throwsA(isA<InvalidFolderException>()),
    );
    await expectLater(
      folders.setFolder(feedA, 'not-a-uuid'),
      throwsA(
        isA<InvalidFolderException>().having((e) => e.issues, 'issues', {
          FolderIssue.id,
        }),
      ),
    );
    await expectLater(
      folders.setFolder(feedA, '3f2504e0-4f89-41d3-9a0c-0305e82c3301'),
      throwsA(
        isA<InvalidFolderException>().having((e) => e.issues, 'issues', {
          FolderIssue.unknownFolder,
        }),
      ),
    );
    expect(await db.select(db.podcastFolders).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('delete tombstones the folder and releases its podcasts', () async {
    final a = await make('A');
    final b = await make('B');
    await folders.setFolder(feedA, a.id);
    await folders.setFolder(feedB, a.id);
    final other = Uri.parse('https://c.example.com/feed');
    await folders.setFolder(other, b.id);
    await clearOutbox();
    now = now.add(const Duration(minutes: 1));
    await folders.delete(a.id);
    expect((await all()).map((f) => f.id), [b.id]);
    expect(await folders.get(a.id), isNull);
    final row = await (db.select(
      db.folders,
    )..where((f) => f.id.equals(a.id))).getSingle();
    expect(row.removed, isTrue);
    expect(row.name, 'A');
    expect(stampedAt(row.updatedAt), isTrue);
    expect(await members(), {other.toString(): b.id});
    final rows = {
      for (final r in await db.select(db.podcastFolders).get()) r.feedUrl: r,
    };
    expect(rows[feedA.toString()]!.folderId, isNull);
    expect(rows[feedB.toString()]!.folderId, isNull);
    expect(stampedAt(rows[feedA.toString()]!.updatedAt), isTrue);
    expect(stampedAt(rows[feedB.toString()]!.updatedAt), isTrue);
    expect(rows[other.toString()]!.folderId, b.id);
    expect(await outbox(), {
      (SyncKind.folder, a.id),
      (SyncKind.podcastFolder, feedA.toString()),
      (SyncKind.podcastFolder, feedB.toString()),
    });
  });

  test('delete of an unknown or deleted folder changes nothing', () async {
    final a = await make();
    await folders.delete(a.id);
    await clearOutbox();
    await folders.delete(a.id);
    await folders.delete('3f2504e0-4f89-41d3-9a0c-0305e82c3301');
    expect(await outbox(), isEmpty);
  });

  test('a membership naming an unknown or removed folder is loose', () async {
    final a = await make();
    await db
        .into(db.podcastFolders)
        .insert(
          PodcastFoldersCompanion.insert(
            feedUrl: feedA.toString(),
            folderId: const Value('3f2504e0-4f89-41d3-9a0c-0305e82c3301'),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );
    await db
        .into(db.podcastFolders)
        .insert(
          PodcastFoldersCompanion.insert(
            feedUrl: feedB.toString(),
            folderId: Value(a.id),
            updatedAt: now,
            deviceId: 'dev',
          ),
        );
    expect(await members(), {feedB.toString(): a.id});
    // A remote tombstone leaves the membership row behind: still loose.
    await db
        .update(db.folders)
        .write(const FoldersCompanion(removed: Value(true)));
    expect(await members(), isEmpty);
  });
}
