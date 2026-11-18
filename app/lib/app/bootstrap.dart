import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:just_audio/just_audio.dart';

import '../data/database/app_database.dart';
import '../data/database/drift_episode_state_repository.dart';
import '../data/database/drift_playback_settings_repository.dart';
import '../data/database/drift_queue_repository.dart';
import '../data/player/audio_session_controller.dart';
import '../data/player/episode_audio_handler.dart';
import '../data/player/just_audio_episode_player.dart';
import '../data/player/listening_progress_tracker.dart';
import '../domain/episode_player.dart';
import '../domain/episode_state_repository.dart';
import '../domain/playback_settings.dart';
import '../domain/queue_advancer.dart';
import '../domain/sleep_timer.dart';
import '../state/providers.dart';

/// The notification channel of the playback notification (Android).
const playbackChannelId = 'com.blackholecast.app.playback';

/// The skip intervals here are only the platform's own defaults for its
/// controls; the handler reads the live settings for every skip.
const _serviceConfig = AudioServiceConfig(
  androidNotificationChannelId: playbackChannelId,
  // An Android system string, not UI text: not localized.
  androidNotificationChannelName: 'Playback',
  androidNotificationOngoing: true,
  androidStopForegroundOnPause: true,
  androidNotificationIcon: 'mipmap/ic_launcher',
  rewindInterval: Duration(seconds: defaultSkipBack),
  fastForwardInterval: Duration(seconds: defaultSkipForward),
);

/// The production player. Interruptions belong to [AudioSessionController],
/// so just_audio's own handling is off.
EpisodePlayer _createPlayer(EpisodeStateRepository states) =>
    JustAudioEpisodePlayer(
      audio: AudioPlayer(handleInterruptions: false),
      states: states,
    );

Future<EpisodeAudioHandler> _initService(
  EpisodeAudioHandler Function() builder,
) => AudioService.init(builder: builder, config: _serviceConfig);

/// Configures the audio session for speech and applies the interruption
/// policy to [player] for the life of the app.
Future<void> _setUpSession(EpisodePlayer player) async {
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.speech());
  // Its stream subscriptions keep it reachable.
  AudioSessionController(
    player,
    interruptions: session.interruptionEventStream,
    becomingNoisy: session.becomingNoisyEventStream,
  );
}

/// Starts the platform side of background audio and returns the provider
/// overrides that share its objects with the widgets.
///
/// Opens the device database, builds the player, the progress tracker, the
/// sleep timer and the queue advancer (the single object that starts the next
/// queued episode, shared with the widgets), registers the [EpisodeAudioHandler] with `AudioService.init`, configures
/// the audio session for speech and wires its interruption policy. Needs the
/// Flutter bindings and the platform channels: call it from `main` (or an
/// integration test), never from widget tests.
///
/// If the audio service or the session cannot start, the app still runs with
/// foreground-only playback: the database, player and tracker created before
/// the failure are reused, and there is no handler override.
///
/// [nextTrackControl] adds a next-track control to the system controls while
/// the queue has episodes; by default only on Android (audio_service turns
/// every control into a system action, so on iOS it would also enable the lock
/// screen's next-track command next to the ±seconds buttons).
///
/// The parameters replace the platform pieces in tests.
Future<List<Override>> bootstrapAudio({
  AppDatabase? database,
  EpisodePlayer Function(EpisodeStateRepository states)? createPlayer,
  Future<EpisodeAudioHandler> Function(EpisodeAudioHandler Function() builder)?
  initService,
  Future<void> Function(EpisodePlayer player)? setUpSession,
  bool? nextTrackControl,
}) async {
  final db = database ?? AppDatabase(driftDatabase(name: 'blackholecast'));
  final states = DriftEpisodeStateRepository(db);
  final player = (createPlayer ?? _createPlayer)(states);
  final tracker = ListeningProgressTracker(player, states);
  final settings = DriftPlaybackSettingsRepository(db);
  final queue = DriftQueueRepository(db);
  final sleepTimer = SleepTimer(player, flush: tracker.flush);
  final advancer = QueueAdvancer(
    player: player,
    queue: queue,
    settings: settings,
    sleepTimer: sleepTimer,
  );

  EpisodeAudioHandler? handler;
  try {
    EpisodeAudioHandler build() => EpisodeAudioHandler(
      player,
      flush: tracker.flush,
      settings: settings,
      queue: advancer,
      nextTrackControl:
          nextTrackControl ?? defaultTargetPlatform == TargetPlatform.android,
    );
    handler = await (initService ?? _initService)(build);
  } catch (e) {
    debugPrint('Background audio unavailable (${e.runtimeType}).');
  }
  try {
    await (setUpSession ?? _setUpSession)(player);
  } catch (e) {
    debugPrint('Audio session setup failed (${e.runtimeType}).');
  }

  return [
    databaseProvider.overrideWithValue(db),
    episodeStateRepositoryProvider.overrideWithValue(states),
    episodePlayerProvider.overrideWithValue(player),
    listeningProgressProvider.overrideWithValue(tracker),
    queueRepositoryProvider.overrideWithValue(queue),
    sleepTimerProvider.overrideWithValue(sleepTimer),
    queueAdvancerProvider.overrideWithValue(advancer),
    if (handler != null) audioHandlerProvider.overrideWithValue(handler),
  ];
}
