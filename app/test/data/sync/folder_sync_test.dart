import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/folder.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// The `folder` and `podcast_folder` item kinds (D24): whole-item
/// last-writer-wins, a tombstone on delete, memberships keyed by feed URL.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late SyncDevice b;

  const id = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
  final feed = Uri.parse('https://a.example.com/feed');

  setUp(() {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    b = SyncDevice(server);
  });

  Future<Folder> make(SyncDevice d, [String name = 'News']) => d.folders.create(
    name: name,
    colour: SmartListColour.sage,
    icon: FolderIcon.news,
  );

  Future<Map<String, String>> members(SyncDevice d) =>
      d.folders.watchMemberships().first;

  test('the full pull level covers 7: a device at 6 pulls everything once more '
      'and sees a folder it missed', () async {
    expect(int.parse(SyncKeys.fullPullLevel), greaterThanOrEqualTo(7));
    await a.sync();
    await (a.db.update(a.db.settings)
          ..where((r) => r.key.equals(SyncKeys.historyPulled)))
        .write(const SettingsCompanion(value: Value('6')));
    final folder = await make(b);
    await b.folders.setFolder(feed, folder.id);
    await b.sync();
    await a.db.delete(a.db.folders).go();
    await a.db.delete(a.db.podcastFolders).go();
    await a.db.delete(a.db.syncOutbox).go();

    final before = server.requests.length;
    await a.sync();

    expect(server.requests[before]['cursor'], isNull, reason: 'full pull');
    expect(await a.folders.get(folder.id), isNotNull);
    expect(await members(a), {feed.toString(): folder.id});
    expect(await a.setting(SyncKeys.historyPulled), SyncKeys.fullPullLevel);
    await a.sync();
    expect(server.requests.last['cursor'], isNotNull, reason: 'only once');
  });

  test('a folder and a membership made on A show on B, unchanged, and are '
      'not queued there', () async {
    final folder = await make(a);
    await a.folders.setFolder(feed, folder.id);
    await a.sync();
    await b.sync();
    expect(await b.folders.get(folder.id), folder);
    expect(await members(b), {feed.toString(): folder.id});
    expect(await b.outbox(), isEmpty);
    expect(await a.outbox(), isEmpty);
  });

  test('the items sent are the strict wire shape', () async {
    final folder = await make(a);
    await a.folders.setFolder(feed, folder.id);
    await a.sync();
    final sent = server.folder('u1', folder.id)!;
    expect(sent.keys.toSet(), {
      'id',
      'name',
      'colour',
      'icon',
      'position',
      'removed',
      'updated_at',
      'device_id',
    });
    expect(sent['name'], 'News');
    expect(sent['colour'], 'sage');
    expect(sent['icon'], 'news');
    expect(sent['position'], 0);
    expect(sent['removed'], isFalse);
    final member = server.podcastFolder('u1', feed.toString())!;
    expect(member['folder_id'], folder.id);
    expect(member['device_id'], await a.db.deviceId());
    a.now = a.now.add(const Duration(minutes: 1));
    await a.folders.setFolder(feed, null);
    await a.sync();
    final out = server.podcastFolder('u1', feed.toString())!;
    expect(out.containsKey('folder_id'), isTrue);
    expect(out['folder_id'], isNull);
  });

  test('an edit wins by stamp: the later one on either device', () async {
    final folder = await make(a);
    await a.sync();
    await b.sync();
    a.now = a.now.add(const Duration(minutes: 1));
    b.now = b.now.add(const Duration(minutes: 2));
    await a.folders.update(folder.copyWith(name: 'From A'));
    await b.folders.update(folder.copyWith(name: 'From B'));
    await b.sync();
    await a.sync();
    await b.sync();
    expect((await a.folders.get(folder.id))!.name, 'From B');
    expect((await b.folders.get(folder.id))!.name, 'From B');
    expect(server.folder('u1', folder.id)!['name'], 'From B');
  });

  test(
    'a membership move wins by stamp and never rewrites the folders',
    () async {
      final one = await make(a, 'One');
      final two = await make(a, 'Two');
      await a.folders.setFolder(feed, one.id);
      await a.sync();
      await b.sync();
      final stampOne = server.folder('u1', one.id)!['updated_at'];
      final stampTwo = server.folder('u1', two.id)!['updated_at'];
      a.now = a.now.add(const Duration(minutes: 1));
      b.now = b.now.add(const Duration(minutes: 2));
      await a.folders.setFolder(feed, two.id);
      await b.folders.setFolder(feed, null);
      await b.sync();
      await a.sync();
      await b.sync();
      expect(await members(a), isEmpty);
      expect(await members(b), isEmpty);
      expect(server.folder('u1', one.id)!['updated_at'], stampOne);
      expect(server.folder('u1', two.id)!['updated_at'], stampTwo);
    },
  );

  test('a delete is a tombstone that reaches the other device and releases '
      'the podcasts there too', () async {
    final folder = await make(a);
    await a.folders.setFolder(feed, folder.id);
    await a.sync();
    await b.sync();
    expect(await members(b), {feed.toString(): folder.id});
    a.now = a.now.add(const Duration(minutes: 1));
    await a.folders.delete(folder.id);
    await a.sync();
    await b.sync();
    expect(server.folder('u1', folder.id)!['removed'], isTrue);
    expect(server.folder('u1', folder.id)!['name'], 'News');
    expect(server.podcastFolder('u1', feed.toString())!['folder_id'], isNull);
    expect(await b.folders.get(folder.id), isNull);
    expect(await b.folders.watchAll().first, isEmpty);
    expect(await members(b), isEmpty);
    expect(await b.outbox(), isEmpty);
  });

  test('an older edit never revives a tombstone', () async {
    final folder = await make(a);
    await a.sync();
    await b.sync();
    b.now = b.now.subtract(const Duration(minutes: 5));
    await b.folders.update(folder.copyWith(name: 'Late'));
    a.now = a.now.add(const Duration(minutes: 1));
    await a.folders.delete(folder.id);
    await a.sync();
    await b.sync();
    expect(await b.folders.get(folder.id), isNull);
    expect(server.folder('u1', folder.id)!['removed'], isTrue);
  });

  test('a membership naming an unknown folder reads as loose', () async {
    server.seedPodcastFolder(
      'u1',
      feedUrl: feed.toString(),
      folderId: id,
      updatedAt: ms(a.now),
    );
    await a.sync();
    expect(await members(a), isEmpty);
    expect((await a.db.select(a.db.podcastFolders).getSingle()).folderId, id);
    // The folder arrives later: the membership takes effect.
    server.seedFolder('u1', id: id, updatedAt: ms(a.now));
    await a.sync();
    expect(await members(a), {feed.toString(): id});
  });

  test('a remote item outside the limits is ignored whole', () async {
    const other = '3f2504e0-4f89-41d3-9a0c-0305e82c3302';
    server.seedFolder('u1', id: other, name: 'x' * 41, updatedAt: ms(a.now));
    server.seedFolder('u1', id: id, name: 'a\u0000b', updatedAt: ms(a.now));
    server.seedFolder('u1', id: id, colour: 'pink', updatedAt: ms(a.now));
    server.seedFolder(
      'u1',
      id: '3f2504e0-4f89-41d3-9a0c-0305e82c3303',
      icon: 'rocket',
      updatedAt: ms(a.now),
    );
    // A valid sibling still applies: one bad item never rejects the page.
    server.seedFolder(
      'u1',
      id: '3f2504e0-4f89-41d3-9a0c-0305e82c3305',
      name: 'Fine',
      updatedAt: ms(a.now),
    );
    server.seedFolder(
      'u1',
      id: '3f2504e0-4f89-41d3-9a0c-0305e82c3304',
      position: -1,
      updatedAt: ms(a.now),
    );
    await a.sync();
    expect(
      [for (final f in await a.db.select(a.db.folders).get()) f.name],
      ['Fine'],
    );
  });

  test(
    'a smart list definition carries folders only when it has some',
    () async {
      final folder = await make(a);
      final plain = await a.smartLists.create(
        name: 'Plain',
        colour: SmartListColour.sky,
        definition: const SmartListDefinition(limit: 10),
      );
      final withFolders = await a.smartLists.create(
        name: 'Folders',
        colour: SmartListColour.sky,
        definition: SmartListDefinition(folders: [folder.id]),
      );
      await a.sync();
      final p = server.smartList('u1', plain.id)!['definition']! as Map;
      final f = server.smartList('u1', withFolders.id)!['definition']! as Map;
      expect(p.containsKey('folders'), isFalse);
      expect(p, hasLength(14));
      expect(f['folders'], [folder.id]);
      expect(f, hasLength(15));
      await b.sync();
      expect((await b.smartLists.get(withFolders.id))!.definition.folders, [
        folder.id,
      ]);
      expect(await b.smartLists.get(plain.id), plain);
    },
  );
}
