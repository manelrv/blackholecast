import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/app/lifecycle_flush.dart';
import 'package:blackholecast/domain/discover.dart';
import 'package:blackholecast/state/discover.dart';
import 'package:blackholecast/state/my_files_auto_delete.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_discover.dart';
import '../support/fake_folder_repository.dart';
import '../support/fake_bookmark_repository.dart';
import '../support/fake_history_repository.dart';
import '../support/fake_listening_stats_repository.dart';
import '../support/fake_smart_list_repository.dart';
import '../support/fake_auto_downloader.dart';
import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_playback_settings_repository.dart';
import '../support/fake_podcast_download_settings_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_refresh_stamp_store.dart';
import '../support/fake_local_files.dart';
import '../support/fake_queue_repository.dart';
import '../support/fake_radio.dart';
import '../support/pump_app.dart';

base class _Names extends ProviderObserver {
  final added = <ProviderBase<Object?>>[];
  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    added.add(context.provider);
  }
}

void main() {
  late FakeEpisodePlayer player;
  late FakeEpisodeStateRepository states;
  final podcast = podcastOf('P');
  final episode = episodeOf('E');

  Future<void> pumpFlush(WidgetTester tester, {bool tracked = true}) async {
    player = FakeEpisodePlayer();
    states = FakeEpisodeStateRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          episodeStateRepositoryProvider.overrideWithValue(states),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            if (tracked) ref.watch(listeningProgressProvider);
            return const LifecycleFlush(child: SizedBox());
          },
        ),
      ),
    );
    await player.play(podcast, episode);
    await tester.pump();
    player.emit(player.state.copyWith(position: const Duration(seconds: 3)));
    await tester.pump();
  }

  for (final state in [
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.detached,
  ]) {
    testWidgets('flushes the position when the app goes $state', (
      tester,
    ) async {
      await pumpFlush(tester);
      expect(states.savePositionCalls, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      expect(states.savePositionCalls, [
        (podcast.feedUrl, 'E', const Duration(seconds: 3)),
      ]);
    });
  }

  for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    testWidgets('does not flush on $state', (tester) async {
      await pumpFlush(tester);
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      expect(states.savePositionCalls, isEmpty);
    });
  }

  testWidgets('writes the counted listening statistics when the app goes '
      'to the background', (tester) async {
    final stats = FakeListeningStatsRepository();
    player = FakeEpisodePlayer();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          listeningStatsRepositoryProvider.overrideWithValue(stats),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            ref.watch(listeningStatsAccumulatorProvider);
            return const LifecycleFlush(child: SizedBox());
          },
        ),
      ),
    );
    await player.play(podcast, episode);
    await tester.pump();
    player.emit(player.state.copyWith(position: const Duration(seconds: 3)));
    await tester.pump();
    expect(stats.addCalls, 0, reason: 'batched, not per position event');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(stats.totals.values.single, [3000, 0, 0]);
  });

  testWidgets('watching playback counts without opening the database', (
    tester,
  ) async {
    final names = _Names();
    player = FakeEpisodePlayer();
    await tester.pumpWidget(
      ProviderScope(
        observers: [names],
        overrides: [episodePlayerProvider.overrideWithValue(player)],
        child: Consumer(
          builder: (context, ref, _) {
            ref.watch(listeningStatsAccumulatorProvider);
            return const SizedBox();
          },
        ),
      ),
    );
    await player.play(podcast, episode);
    await tester.pump();
    player.emit(player.state.copyWith(position: const Duration(seconds: 3)));
    await tester.pump();
    expect(names.added, contains(listeningStatsAccumulatorProvider));
    expect(names.added, isNot(contains(databaseProvider)));
    expect(names.added, isNot(contains(listeningStatsRepositoryProvider)));
  });

  testWidgets('does not create the tracker if it never existed', (
    tester,
  ) async {
    await pumpFlush(tester, tracked: false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(states.savePositionCalls, isEmpty);
  });

  testWidgets('the app opens no database and no audio handler in tests', (
    tester,
  ) async {
    final names = _Names();
    await tester.pumpWidget(
      ProviderScope(
        observers: [names],
        overrides: [
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          // The real controller keeps its last refresh time in the database.
          refreshStampStoreProvider.overrideWithValue(FakeRefreshStampStore()),
          episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
          playbackSettingsRepositoryProvider.overrideWithValue(
            FakePlaybackSettingsRepository(),
          ),
          episodeStateRepositoryProvider.overrideWithValue(
            FakeEpisodeStateRepository(),
          ),
          queueRepositoryProvider.overrideWithValue(FakeQueueRepository()),
          // The continue row reads the stored files of My files.
          localFileLibraryProvider.overrideWithValue(FakeLocalFileLibrary()),
          // Its automatic deletion reads device settings: none here.
          autoDeleteStoreProvider.overrideWithValue(MemoryAutoDeleteStore()),
          downloadManagerProvider.overrideWithValue(FakeDownloadManager()),
          autoDownloaderProvider.overrideWithValue(FakeAutoDownloader()),
          podcastDownloadSettingsRepositoryProvider.overrideWithValue(
            FakePodcastDownloadSettingsRepository(),
          ),
          folderRepositoryProvider.overrideWithValue(FakeFolderRepository()),
          historyRepositoryProvider.overrideWithValue(FakeHistoryRepository()),
          listeningStatsRepositoryProvider.overrideWithValue(
            FakeListeningStatsRepository(),
          ),
          bookmarkRepositoryProvider.overrideWithValue(
            FakeBookmarkRepository(),
          ),
          // Home's "Your stations" row reads the favourites, a database read.
          radioFavouritesRepositoryProvider.overrideWithValue(
            FakeRadioFavouritesRepository(),
          ),
          smartListRepositoryProvider.overrideWithValue(
            FakeSmartListRepository(),
          ),
          // Home with no subscriptions suggests trending podcasts: the
          // directory's cache is a database read in production.
          discoverRepositoryProvider.overrideWithValue(
            DiscoverRepository(
              api: FakeDiscoverApi(),
              cache: MemoryDiscoverCache(),
            ),
          ),
        ],
        child: const BlackholeCastApp(),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(names.added, isNot(contains(databaseProvider)));
    expect(names.added, isNot(contains(audioHandlerProvider)));
  });
}
