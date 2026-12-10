import 'dart:convert';

import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/generated_transcript_sync.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// A local change of a synced item beats the version it replaces, also when
/// another device stamped that version ahead of this one's clock (within the
/// server's allowed skew): the probe of every kind. Another device's item,
/// stamped 30 s ahead, is pulled; the same item is edited here; two syncs
/// later the server holds the local edit and the outbox is empty.
void main() {
  late FakeSyncServer server;
  late SyncDevice a;
  late String aId;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();
  final ahead = ms(syncEpoch) + 30000;
  const folderId = '3f2504e0-4f89-41d3-9a0c-0305e82c3301';
  const otherFolderId = '3f2504e0-4f89-41d3-9a0c-0305e82c3302';
  const bookmarkId = '3f2504e0-4f89-41d3-9a0c-0305e82c3304';

  setUp(() async {
    server = FakeSyncServer(clock: () => a.now);
    a = SyncDevice(server);
    aId = await a.db.deviceId();
  });

  /// Two syncs (the second proves nothing is left to send) and the outbox.
  Future<void> settle() async {
    await a.sync();
    await a.sync();
    expect(await a.outbox(), isEmpty);
  }

  /// The server's [item] is this device's, stamped after [floor].
  void won(Map<String, Object?>? item, [int? floor]) {
    expect(item, isNotNull);
    expect(item!['updated_at'] as int, greaterThan(floor ?? ahead));
    expect(item['device_id'], aId);
  }

  Future<void> subscribed() async {
    await a.podcasts.subscribe(feed);
    await a.sync();
  }

  group('episode state and archive', () {
    setUp(() async {
      await subscribed();
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        positionMs: 5000,
        updatedAt: ahead,
      );
      await a.sync();
    });

    Map<String, Object?>? state() => server.episodeState('u1', feedKey, 'g1');

    test('position', () async {
      await a.states.savePosition(feed, 'g1', const Duration(seconds: 9));
      await settle();
      won(state());
      expect(state()!['position_ms'], 9000);
    });

    test('played', () async {
      await a.states.markPlayed(feed, 'g1');
      await settle();
      won(state());
      expect(state()!['played'], isTrue);
    });

    test('unplayed', () async {
      await a.states.markUnplayed(feed, 'g1');
      await settle();
      won(state());
      expect(state()!['played'], isFalse);
    });

    test('restore', () async {
      await a.states.restoreState(
        feed,
        'g1',
        const EpisodeState(position: Duration(seconds: 3)),
      );
      await settle();
      won(state());
      expect(state()!['position_ms'], 3000);
    });

    test('bulk mark played and unplayed', () async {
      server.seedEpisodeState(
        'u1',
        feedUrl: feedKey,
        guid: 'g2',
        played: true,
        updatedAt: ahead + 5000,
      );
      await a.sync();
      await a.states.markPlayedMany(feed, ['g1', 'g2']);
      await settle();
      won(state());
      expect(state()!['played'], isTrue);
      // g2 was already played: untouched, still the other device's.
      expect(
        server.episodeState('u1', feedKey, 'g2')!['device_id'],
        'other-device',
      );

      await a.states.markUnplayedMany(feed, ['g1', 'g2']);
      await settle();
      won(state());
      won(server.episodeState('u1', feedKey, 'g2'), ahead + 5000);
      expect(server.episodeState('u1', feedKey, 'g2')!['played'], isFalse);
    });

    test('archive and unarchive', () async {
      server.seedEpisodeArchive(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        archived: false,
        updatedAt: ahead,
      );
      await a.sync();
      await a.states.archive(feed, 'g1');
      await settle();
      won(server.episodeArchive('u1', feedKey, 'g1'));
      expect(server.episodeArchive('u1', feedKey, 'g1')!['archived'], isTrue);
    });
  });

  test('subscription: unsubscribe after a newer pulled version', () async {
    server.seedSubscription('u1', feedUrl: feedKey, updatedAt: ahead);
    await a.sync();
    await a.podcasts.unsubscribe(feed);
    await settle();
    won(server.subscription('u1', feedKey));
    expect(server.subscription('u1', feedKey)!['removed'], isTrue);
  });

  test('queue: a change after a newer pulled queue, and the unsubscribe '
      'that empties it', () async {
    await a.podcasts.subscribe(feed);
    await a.sync();
    server.seedQueue('u1', items: [(feedKey, 'g1')], updatedAt: ahead);
    await a.sync();
    final p = (await a.podcasts.watchSubscriptions().first).single;
    await a.queue.addLast(p, p.episodes[1]);
    await settle();
    won(server.queue('u1'));
    expect(
      [
        for (final i in server.queue('u1')!['items'] as List)
          (i as Map)['guid'],
      ],
      ['g1', 'g2'],
    );

    server.seedQueue(
      'u1',
      items: [(feedKey, 'g1'), (feedKey, 'g2')],
      updatedAt: ahead + 10000,
    );
    await a.sync();
    await a.podcasts.unsubscribe(feed);
    await settle();
    expect(server.subscription('u1', feedKey)!['removed'], isTrue);
    won(server.queue('u1'), ahead + 10000);
    expect(server.queue('u1')!['items'], isEmpty);
  });

  test('settings, podcast settings and episode sort', () async {
    server.seedSetting(
      'u1',
      key: 'playback_speed',
      value: 2.0,
      updatedAt: ahead,
    );
    server.seedPodcastSettings(
      'u1',
      feedUrl: feedKey,
      speed: 2.0,
      updatedAt: ahead,
    );
    server.seedEpisodeSort(
      'u1',
      feedUrl: feedKey,
      sort: 'oldest',
      updatedAt: ahead,
    );
    await a.sync();

    await a.settings.setSpeed(1.5);
    await a.podcastSettings.setSpeed(feed, 1.3);
    await a.podcastSettings.setEpisodeSort(feed, EpisodeSort.longest);
    await settle();

    won(server.setting('u1', 'playback_speed'));
    expect(server.setting('u1', 'playback_speed')!['value'], 1.5);
    won(server.podcastSettings('u1', feedKey));
    expect(server.podcastSettings('u1', feedKey)!['speed'], 1.3);
    won(server.episodeSort('u1', feedKey));
    expect(server.episodeSort('u1', feedKey)!['sort'], 'longest');
  });

  test('history: record, remove and clear', () async {
    await subscribed();
    final p = (await a.podcasts.watchSubscriptions().first).single;
    server.seedHistory('u1', feedUrl: feedKey, guid: 'g1', listenedAt: ahead);
    server.seedHistory(
      'u1',
      feedUrl: feedKey,
      guid: 'g2',
      listenedAt: ahead + 5000,
    );
    await a.sync();

    await a.history.record(p, p.episodes[0]);
    await settle();
    won(server.history('u1', feedKey, 'g1'));
    expect(server.history('u1', feedKey, 'g1')!['removed'], isFalse);

    server.seedHistory(
      'u1',
      feedUrl: feedKey,
      guid: 'g1',
      listenedAt: ahead + 10000,
    );
    await a.sync();
    await a.history.remove(feed, 'g1');
    await settle();
    won(server.history('u1', feedKey, 'g1'), ahead + 10000);
    expect(server.history('u1', feedKey, 'g1')!['removed'], isTrue);

    // g2 is stamped ahead of every local stamp: one clear stamp beats all.
    await a.history.clear();
    await settle();
    won(server.history('u1', feedKey, 'g2'), ahead + 5000);
    expect(server.history('u1', feedKey, 'g2')!['removed'], isTrue);
  });

  test('listening statistics of this device', () async {
    server.seedListeningStat(
      'u1',
      day: '2026-05-01',
      feedUrl: feedKey,
      deviceId: aId,
      listenedMs: 1000,
      updatedAt: ahead,
    );
    await a.sync();
    await a.stats.add([
      StatsIncrement(
        day: '2026-05-01',
        feedUrl: feed,
        listened: const Duration(seconds: 4),
      ),
    ]);
    await settle();
    final item = server.listeningStat('u1', '2026-05-01', feedKey, aId);
    won(item);
    expect(item!['listened_ms'], 5000);
  });

  test('folders: edit, move, set, delete with its memberships', () async {
    await subscribed();
    void seed(int at, {String? member}) {
      server.seedFolder(
        'u1',
        id: folderId,
        name: 'Old',
        position: 0,
        updatedAt: at,
      );
      server.seedFolder(
        'u1',
        id: otherFolderId,
        name: 'Other',
        position: 1,
        updatedAt: at,
      );
      server.seedPodcastFolder(
        'u1',
        feedUrl: feedKey,
        folderId: member,
        updatedAt: at,
      );
    }

    seed(ahead, member: folderId);
    await a.sync();
    final folder = (await a.folders.get(folderId))!;

    await a.folders.update(folder.copyWith(name: 'New'));
    await settle();
    won(server.folder('u1', folderId));
    expect(server.folder('u1', folderId)!['name'], 'New');

    seed(ahead + 10000, member: folderId);
    await a.sync();
    await a.folders.move(otherFolderId, -1);
    await settle();
    won(server.folder('u1', otherFolderId), ahead + 10000);
    won(server.folder('u1', folderId), ahead + 10000);
    expect(server.folder('u1', otherFolderId)!['position'], 0);

    seed(ahead + 20000, member: folderId);
    await a.sync();
    await a.folders.setFolder(feed, otherFolderId);
    await settle();
    won(server.podcastFolder('u1', feedKey), ahead + 20000);
    expect(server.podcastFolder('u1', feedKey)!['folder_id'], otherFolderId);

    seed(ahead + 40000, member: otherFolderId);
    await a.sync();
    await a.folders.delete(otherFolderId);
    await settle();
    won(server.folder('u1', otherFolderId), ahead + 40000);
    expect(server.folder('u1', otherFolderId)!['removed'], isTrue);
    won(server.podcastFolder('u1', feedKey), ahead + 40000);
    expect(server.podcastFolder('u1', feedKey)!['folder_id'], isNull);
  });

  test('smart lists: update and delete', () async {
    const definition = SmartListDefinition(downloadedOnly: true);
    final created = await a.smartLists.create(
      name: 'x',
      colour: SmartListColour.sage,
      definition: definition,
    );
    await a.sync();
    void seed(int at) => server.seedSmartList(
      'u1',
      id: created.id,
      name: 'Remote',
      definition: definition.toJson(),
      updatedAt: at,
    );

    seed(ahead);
    await a.sync();
    await a.smartLists.update(created.copyWith(name: 'Local'));
    await settle();
    won(server.smartList('u1', created.id));
    expect(server.smartList('u1', created.id)!['name'], 'Local');

    seed(ahead + 10000);
    await a.sync();
    await a.smartLists.delete(created.id);
    await settle();
    won(server.smartList('u1', created.id), ahead + 10000);
    expect(server.smartList('u1', created.id)!['removed'], isTrue);
  });

  test('bookmarks: note, delete and restore', () async {
    void seed(int at, {bool removed = false}) => server.seedBookmark(
      'u1',
      id: bookmarkId,
      feedUrl: feedKey,
      note: 'remote',
      removed: removed,
      updatedAt: at,
    );

    seed(ahead);
    await a.sync();
    await a.bookmarks.setNote(bookmarkId, 'local');
    await settle();
    won(server.bookmark('u1', bookmarkId));
    expect(server.bookmark('u1', bookmarkId)!['note'], 'local');

    seed(ahead + 10000);
    await a.sync();
    await a.bookmarks.delete(bookmarkId);
    await settle();
    won(server.bookmark('u1', bookmarkId), ahead + 10000);
    expect(server.bookmark('u1', bookmarkId)!['removed'], isTrue);

    seed(ahead + 20000, removed: true);
    await a.sync();
    await a.bookmarks.restore(bookmarkId);
    await settle();
    won(server.bookmark('u1', bookmarkId), ahead + 20000);
    expect(server.bookmark('u1', bookmarkId)!['removed'], isFalse);
  });

  group('generated transcripts', () {
    const vtt = 'WEBVTT\n\n00:00.000 --> 00:01.000\nhola\n';
    final id = generatedTranscriptId(feed, 'g1');

    setUp(() async {
      final sha = server.seedBlob('u1', id, utf8.encode(vtt));
      server.seedGeneratedTranscript(
        'u1',
        feedUrl: feedKey,
        guid: 'g1',
        sha256: sha,
        size: vtt.length,
        updatedAt: ahead,
      );
      await a.sync();
    });

    test('generating again replaces the pulled version', () async {
      await a.generate(feed, 'g1', vtt.replaceAll('hola', 'adios'));
      await settle();
      won(server.generatedTranscript('u1', id));
    });

    test('the creation time is the clock, not the floored stamp', () async {
      await a.generate(feed, 'g1', vtt.replaceAll('hola', 'adios'));
      final row = await a.db.select(a.db.generatedTranscripts).getSingle();
      expect(row.updatedAt.millisecondsSinceEpoch, greaterThan(ahead));
      expect(row.createdAt.millisecondsSinceEpoch, lessThan(ahead));
    });

    test('deleting tombstones after the pulled version', () async {
      await a.deleteGenerated(feed, 'g1');
      await settle();
      won(server.generatedTranscript('u1', id));
      expect(server.generatedTranscript('u1', id)!['removed'], isTrue);
    });
  });
}
