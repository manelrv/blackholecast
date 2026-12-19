import 'package:blackholecast/data/export/export_documents.dart';
import 'package:blackholecast/domain/listening_stats.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_sync_server.dart';
import '../../support/sync_device.dart';

/// S4: My files and their listening never leave the device, so a data export
/// does not carry them either; the other entries are untouched.
void main() {
  test('the export leaves My files out and keeps normal episodes', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    final feed = Uri.parse('https://a.example.com/feed');
    final local = Podcast(feedUrl: localFilesFeedUrl, title: 'Disc');
    Episode episode(String guid) => Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(url: Uri.parse('https://a.example.com/$guid.mp3')),
    );
    await d.states.savePosition(
      localFilesFeedUrl,
      'f1',
      const Duration(seconds: 3),
    );
    await d.states.archive(localFilesFeedUrl, 'f1');
    await d.history.record(local, episode('f1'));
    await d.stats.add([
      StatsIncrement(
        day: '2026-05-01',
        feedUrl: localFilesFeedUrl,
        listened: const Duration(minutes: 1),
      ),
      StatsIncrement(
        day: '2026-05-01',
        feedUrl: feed,
        listened: const Duration(minutes: 2),
      ),
    ]);
    await d.states.savePosition(feed, 'g1', const Duration(seconds: 9));
    await d.history.record(Podcast(feedUrl: feed, title: 'A'), episode('g1'));

    final docs = await buildExportDocuments(d.db, syncEpoch);

    List<Object?> column(String doc, String list, String key) => [
      for (final e in docs[doc]![list]! as List) (e as Map)[key],
    ];
    expect(column('episodes.json', 'episodes', 'feedUrl'), [feed.toString()]);
    expect(column('history.json', 'history', 'feedUrl'), [feed.toString()]);
    expect(column('stats.json', 'stats', 'feedUrl'), [feed.toString()]);
    expect(docs.toString(), isNot(contains('blackholecast-local')));
  });

  test('per-podcast settings set while a local file plays are neither '
      'exported nor queued for sync', () async {
    final d = SyncDevice(FakeSyncServer(clock: () => syncEpoch));
    final feed = Uri.parse('https://a.example.com/feed');
    await d.podcastSettings.setSkipSponsorChapters(localFilesFeedUrl, true);
    await d.podcastSettings.setSkipSponsorChapters(feed, true);

    final docs = await buildExportDocuments(d.db, syncEpoch);

    final settings = docs['settings.json']!['podcastSettings']! as List;
    expect(
      [for (final p in settings) (p as Map)['feedUrl']],
      [feed.toString()],
    );
    expect(docs.toString(), isNot(contains('blackholecast-local')));
    expect(
      [for (final o in await d.outbox()) o.$2],
      [feed.toString()],
      reason: 'only the normal podcast is queued',
    );
  });
}
