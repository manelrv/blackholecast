import 'package:blackholecast/app/app.dart';
import 'package:blackholecast/domain/auto_downloader.dart';
import 'package:blackholecast/domain/background_refresh.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/network_status.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_download_settings.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auto_downloader.dart';
import 'fake_download_manager.dart';
import 'fake_episode_chapters.dart';
import 'fake_episode_player.dart';
import 'fake_episode_transcripts.dart';
import 'fake_episode_state_repository.dart';
import 'fake_playback_settings_repository.dart';
import 'fake_network_status.dart';
import 'fake_new_episode_notifier.dart';
import 'fake_podcast_download_settings_repository.dart';
import 'fake_podcast_playback_settings_repository.dart';
import 'fake_podcast_repository.dart';
import 'fake_queue_repository.dart';
import 'fake_sync_controller.dart';

Future<void> pumpApp(
  WidgetTester tester,
  FakePodcastRepository repository, {
  String locale = 'en',
  void Function(Podcast, Episode)? onEpisodeTap,
  EpisodePlayer? player,
  EpisodeStateRepository? episodeStates,
  PlaybackSettingsRepository? settings,
  QueueRepository? queue,
  DownloadManager? downloads,
  EpisodeChapters? chapters,
  EpisodeTranscripts? transcripts,
  NetworkStatus? network,
  NewEpisodeNotifier? notifier,
  AutoDownloader? autoDownloader,
  PodcastDownloadSettingsRepository? downloadSettings,
  PodcastPlaybackSettingsRepository? podcastPlayback,
  FakeSyncController? sync,
  List<Override> overrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        podcastRepositoryProvider.overrideWithValue(repository),
        episodePlayerProvider.overrideWithValue(player ?? FakeEpisodePlayer()),
        episodeStateRepositoryProvider.overrideWithValue(
          episodeStates ?? FakeEpisodeStateRepository(),
        ),
        playbackSettingsRepositoryProvider.overrideWithValue(
          settings ?? FakePlaybackSettingsRepository(),
        ),
        queueRepositoryProvider.overrideWithValue(
          queue ?? FakeQueueRepository(),
        ),
        downloadManagerProvider.overrideWithValue(
          downloads ?? FakeDownloadManager(),
        ),
        episodeChaptersProvider.overrideWithValue(
          chapters ?? FakeEpisodeChapters(),
        ),
        episodeTranscriptsProvider.overrideWithValue(
          transcripts ?? FakeEpisodeTranscripts(),
        ),
        networkStatusProvider.overrideWithValue(network ?? FakeNetworkStatus()),
        newEpisodeNotifierProvider.overrideWithValue(
          notifier ?? FakeNewEpisodeNotifier(),
        ),
        autoDownloaderProvider.overrideWithValue(
          autoDownloader ?? FakeAutoDownloader(),
        ),
        podcastDownloadSettingsRepositoryProvider.overrideWithValue(
          downloadSettings ?? FakePodcastDownloadSettingsRepository(),
        ),
        podcastPlaybackSettingsRepositoryProvider.overrideWithValue(
          podcastPlayback ?? FakePodcastPlaybackSettingsRepository(),
        ),
        syncControllerProvider.overrideWithValue(sync ?? FakeSyncController()),
        ...overrides,
        if (onEpisodeTap != null)
          episodeTapProvider.overrideWithValue(onEpisodeTap),
      ],
      child: BlackholeCastApp(locale: Locale(locale)),
    ),
  );
  await tester.pumpAndSettle();
}

Podcast podcastOf(
  String title, {
  String? author,
  Uri? imageUrl,
  PodcastType type = PodcastType.episodic,
  List<Episode> episodes = const [],
}) => Podcast(
  feedUrl: Uri.parse('https://example.com/${title.toLowerCase()}.xml'),
  title: title,
  author: author,
  imageUrl: imageUrl,
  type: type,
  episodes: episodes,
);

Episode episodeOf(
  String title, {
  DateTime? publishedAt,
  Duration? duration,
  int? season,
  double? number,
  String? numberDisplay,
}) => Episode(
  guid: title,
  title: title,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$title.mp3')),
  publishedAt: publishedAt,
  duration: duration,
  season: season,
  number: number,
  numberDisplay: numberDisplay,
);
