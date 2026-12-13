import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_playback_settings_repository.dart';
import 'package:blackholecast/data/database/drift_podcast_repository.dart';
import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/podcast/episode_filter_bar.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_sync_server.dart';
import '../support/pump_app.dart';
import '../support/sync_device.dart';

const _feedXml = '''
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel><title>Sort show</title>
    <item><title>Newest</title><guid>new</guid>
      <enclosure url="https://cdn.example.com/new.mp3" type="audio/mpeg"/>
      <pubDate>03 Jan 2026 00:00:00 +0000</pubDate>
      <itunes:duration>30</itunes:duration>
    </item>
    <item><title>Middle</title><guid>middle</guid>
      <enclosure url="https://cdn.example.com/middle.mp3" type="audio/mpeg"/>
      <pubDate>02 Jan 2026 00:00:00 +0000</pubDate>
      <itunes:duration>10</itunes:duration>
    </item>
    <item><title>Oldest</title><guid>old</guid>
      <enclosure url="https://cdn.example.com/old.mp3" type="audio/mpeg"/>
      <pubDate>01 Jan 2026 00:00:00 +0000</pubDate>
      <itunes:duration>20</itunes:duration>
    </item>
  </channel>
</rss>''';

/// The episode order reaches a podcast screen that is already open, from a
/// sync apply and from the global default (D45), on the real database.
void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final feed = Uri.parse('https://example.com/sort-show.xml');
  late FakeSyncServer server;
  late SyncDevice device;
  late AppDatabase db;
  late DriftPodcastRepository repository;
  late DriftPlaybackSettingsRepository globalSettings;
  late DriftPodcastPlaybackSettingsRepository podcastSettings;

  setUp(() {
    server = FakeSyncServer(clock: () => device.now);
    // The sync device brings the real SyncEngine over the same database the
    // screen reads; closeStreamsSynchronously lets the live streams end with
    // the widget tree.
    device = SyncDevice(
      server,
      executor: DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    db = device.db;
    repository = DriftPodcastRepository(
      db,
      FeedFetcher(
        client: MockClient((_) async => http.Response(_feedXml, 200)),
        userAgent: 'test',
      ),
    );
    globalSettings = DriftPlaybackSettingsRepository(db);
    podcastSettings = DriftPodcastPlaybackSettingsRepository(db);
  });

  Future<void> openPodcast(WidgetTester tester) async {
    await pumpApp(
      tester,
      repository,
      episodeStates: DriftEpisodeStateRepository(db),
      settings: globalSettings,
      podcastPlayback: podcastSettings,
      overrides: [
        screenPreferencesRepositoryProvider.overrideWithValue(
          InMemoryScreenPreferences(),
        ),
      ],
    );
    await tester.tap(find.byKey(ValueKey(feed)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tab-unplayed')));
    await tester.pumpAndSettle();
  }

  void expectOrder(WidgetTester tester, String label, List<String> titles) {
    final rows = tester.widgetList<ListTile>(find.byType(ListTile));
    expect(
      [
        find.text(l10n.sortButton(label)).evaluate().length,
        rows.map((row) => (row.title! as Text).data!).toList(),
      ],
      [1, titles],
      reason: 'Sort label and rows for $label',
    );
  }

  /// The "Default (…)" entry of the open screen's order menu, as rendered.
  Future<void> expectDefaultOption(WidgetTester tester, String label) async {
    await tester.tap(find.byKey(const ValueKey('episode-sort')));
    await tester.pumpAndSettle();
    final option = find.widgetWithText(
      CheckedPopupMenuItem<EpisodeSortChoice>,
      l10n.sortDefaultOption(label),
    );
    expect(option, findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
  }

  /// One sync run of the real engine while the screen is open. `runAsync`
  /// alone never finishes it (the screen's live queries wait on the fake
  /// zone), so the clock and real time advance in turns until it ends.
  Future<void> syncWhileOpen(WidgetTester tester) async {
    var done = false;
    final run = device.sync().whenComplete(() => done = true);
    for (var i = 0; !done && i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    expect(done, isTrue, reason: 'the sync run ended');
    await run;
  }

  const newestFirst = ['Newest', 'Middle', 'Oldest'];
  const oldestFirst = ['Oldest', 'Middle', 'Newest'];
  const longestFirst = ['Newest', 'Oldest', 'Middle'];
  const shortestFirst = ['Middle', 'Oldest', 'Newest'];

  testWidgets('an order applied by sync reaches the open screen', (
    tester,
  ) async {
    await tester.runAsync(() => repository.subscribe(feed));
    await tester.runAsync(device.sync);
    final t0 = ms(syncEpoch);
    try {
      await openPodcast(tester);
      expectOrder(tester, l10n.sortNewestFirst, newestFirst);

      // Another device's order arrives; the real SyncEngine applies it.
      server.seedEpisodeSort(
        'u1',
        feedUrl: feed.toString(),
        sort: 'shortest',
        updatedAt: t0 + 1000,
        deviceId: 'dev-x',
      );
      await syncWhileOpen(tester);
      await tester.pumpAndSettle();
      expectOrder(tester, l10n.smartListSortShortest, shortestFirst);

      // A newer "Default" arrives: back to the global order.
      server.seedEpisodeSort(
        'u1',
        feedUrl: feed.toString(),
        updatedAt: t0 + 2000,
        deviceId: 'dev-x',
      );
      await syncWhileOpen(tester);
      await tester.pumpAndSettle();
      expectOrder(tester, l10n.sortNewestFirst, newestFirst);
      await expectDefaultOption(tester, l10n.sortNewestFirst);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the global default reaches an open screen without its own '
      'order', (tester) async {
    await repository.subscribe(feed);
    try {
      await openPodcast(tester);
      expectOrder(tester, l10n.sortNewestFirst, newestFirst);

      // As Settings does.
      await tester.runAsync(
        () => globalSettings.setDefaultEpisodeSort(EpisodeSort.oldest),
      );
      await tester.pumpAndSettle();
      expectOrder(tester, l10n.sortOldestFirst, oldestFirst);
      await expectDefaultOption(tester, l10n.sortOldestFirst);

      await tester.runAsync(
        () => globalSettings.setDefaultEpisodeSort(EpisodeSort.longest),
      );
      await tester.pumpAndSettle();
      expectOrder(tester, l10n.smartListSortLongest, longestFirst);
      await expectDefaultOption(tester, l10n.smartListSortLongest);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the global default does not change a podcast with its own '
      'order', (tester) async {
    await repository.subscribe(feed);
    await podcastSettings.setEpisodeSort(feed, EpisodeSort.shortest);
    try {
      await openPodcast(tester);
      expectOrder(tester, l10n.smartListSortShortest, shortestFirst);

      await tester.runAsync(
        () => globalSettings.setDefaultEpisodeSort(EpisodeSort.oldest),
      );
      await tester.pumpAndSettle();
      expectOrder(tester, l10n.smartListSortShortest, shortestFirst);
      await expectDefaultOption(tester, l10n.sortOldestFirst);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
