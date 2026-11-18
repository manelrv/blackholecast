import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../data/database/app_database.dart';
import '../data/database/drift_episode_state_repository.dart';
import '../data/player/audio_session_controller.dart';
import '../data/player/episode_audio_handler.dart';
import '../data/player/just_audio_episode_player.dart';
import '../data/player/listening_progress_tracker.dart';
import '../state/providers.dart';

/// The notification channel of the playback notification (Android).
const playbackChannelId = 'com.blackholecast.app.playback';

/// Starts the platform side of background audio and returns the provider
/// overrides that share its objects with the widgets.
///
/// Opens the device database, builds the player and the progress tracker,
/// registers the [EpisodeAudioHandler] with `AudioService.init`, configures
/// the audio session for speech and wires its interruption policy. Needs the
/// Flutter bindings and the platform channels: call it from `main` (or an
/// integration test), never from widget tests.
Future<List<Override>> bootstrapAudio() async {
  final database = AppDatabase(driftDatabase(name: 'blackholecast'));
  final states = DriftEpisodeStateRepository(database);
  final player = JustAudioEpisodePlayer(states: states);
  final tracker = ListeningProgressTracker(player, states);

  final handler = await AudioService.init(
    builder: () => EpisodeAudioHandler(player, flush: tracker.flush),
    config: const AudioServiceConfig(
      androidNotificationChannelId: playbackChannelId,
      // An Android system string, not UI text: not localized.
      androidNotificationChannelName: 'Playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidNotificationIcon: 'mipmap/ic_launcher',
      rewindInterval: rewindStep,
      fastForwardInterval: fastForwardStep,
    ),
  );

  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.speech());
  // Lives as long as the app: its stream subscriptions keep it reachable.
  AudioSessionController(
    player,
    interruptions: session.interruptionEventStream,
    becomingNoisy: session.becomingNoisyEventStream,
  );

  return [
    databaseProvider.overrideWithValue(database),
    episodeStateRepositoryProvider.overrideWithValue(states),
    episodePlayerProvider.overrideWithValue(player),
    listeningProgressProvider.overrideWithValue(tracker),
    audioHandlerProvider.overrideWithValue(handler),
  ];
}
