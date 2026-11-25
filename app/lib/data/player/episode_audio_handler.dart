import 'dart:async';

import 'package:audio_service/audio_service.dart' as audio;

import '../../domain/episode_player.dart';
import '../../domain/playback_settings.dart';
import '../../domain/queue_advancer.dart';

/// Name of the custom action behind the Android "next episode" control.
const nextEpisodeActionName = 'nextEpisode';

/// The Android control that plays the next queued episode. A custom action,
/// not `skipToNext`: audio_service gives `skipToNext` no origin (the
/// notification button may arrive as a media key, a car as a transport
/// command), so only a custom action cannot be mistaken for the headset or car
/// next button, which follow the buttons setting.
final nextEpisodeControl = audio.MediaControl.custom(
  androidIcon: 'drawable/audio_service_skip_next',
  label: 'Next episode',
  name: nextEpisodeActionName,
);

/// Name of the custom action behind the Android "bookmark" control.
const bookmarkActionName = 'bookmark';

/// The Android control that saves a bookmark at the current position (S4a).
/// A custom action: audio_service 0.18 never enables iOS's
/// `MPRemoteCommandCenter.bookmarkCommand` (it disables it on setup and the
/// plugin has no path to it, a `TODO` in `AudioServicePlugin.m`), and on iOS
/// every [audio.MediaControl] becomes a standard lock-screen command, so this
/// control is for Android's notification only. The label is the accessibility
/// text of the notification action, in English like [nextEpisodeControl]'s.
///
/// Visible in the notification from Android 13 only: on API 26 to 32 audio_service
/// 0.18.19 draws just the native actions (play, pause, stop, skip, ...), whose
/// key events are indistinguishable from a headset button, so a custom control
/// cannot be shown there without patching the plugin (the same limit as
/// [nextEpisodeControl]). The control still reaches the media session.
final bookmarkMediaControl = audio.MediaControl.custom(
  androidIcon: 'drawable/ic_bookmark_notification',
  label: 'Bookmark',
  name: bookmarkActionName,
);

/// The system media item for [state]; null while nothing is loaded.
///
/// The id is the enclosure URL, the album the podcast title and the artist the
/// podcast author. The art is the episode image, else the podcast cover. The
/// title is the episode's; while a chapter with a title plays (S8) it is
/// "Chapter \u2014 Episode". The chapter's own image is not used: the art would
/// flicker on every chapter.
audio.MediaItem? mediaItemFor(PlaybackState state) {
  final episode = state.episode;
  if (episode == null) return null;
  final podcast = state.podcast;
  final chapter = state.chapter;
  return audio.MediaItem(
    id: episode.enclosure.url.toString(),
    title: chapter == null || chapter.title.isEmpty
        ? episode.title
        : '${chapter.title} \u2014 ${episode.title}',
    album: podcast?.title,
    artist: podcast?.author,
    artUri: episode.imageUrl ?? podcast?.imageUrl,
    duration: state.duration,
  );
}

/// The system playback state for [state]: controls, actions, processing state
/// and position. Nothing loaded is idle, without controls.
///
/// With [nextControl] the [nextEpisodeControl] (a custom action) follows
/// fast-forward. With [bookmarkControl] the [bookmarkMediaControl] comes last.
/// Both are for Android's notification only: on iOS a control turns into a
/// lock-screen command, and the lock screen stays on ±seconds.
audio.PlaybackState playbackStateFor(
  PlaybackState state, {
  bool nextControl = false,
  bool bookmarkControl = false,
}) {
  if (state.episode == null) {
    return audio.PlaybackState(
      processingState: audio.AudioProcessingState.idle,
    );
  }
  final failed = state.error != null;
  final playing = state.playing && !failed;
  return audio.PlaybackState(
    controls: [
      audio.MediaControl.rewind,
      if (playing) audio.MediaControl.pause else audio.MediaControl.play,
      audio.MediaControl.fastForward,
      if (nextControl) nextEpisodeControl,
      if (bookmarkControl) bookmarkMediaControl,
    ],
    systemActions: const {
      audio.MediaAction.seek,
      audio.MediaAction.seekBackward,
      audio.MediaAction.seekForward,
    },
    androidCompactActionIndices: const [0, 1, 2],
    processingState: failed
        ? audio.AudioProcessingState.error
        : state.completed
        ? audio.AudioProcessingState.completed
        : state.loading
        ? audio.AudioProcessingState.loading
        : audio.AudioProcessingState.ready,
    playing: playing,
    updatePosition: state.position,
    speed: state.speed,
    errorMessage: failed ? '${state.error}' : null,
  );
}

/// Exposes an [EpisodePlayer] to the system: lock screen, notification and
/// headset buttons. It owns no audio; it mirrors the player's state and turns
/// system commands into player calls.
///
/// [flush] saves the listening position right away; it runs on [stop].
///
/// Rewind and fast-forward skip by the intervals in [settings], read at the
/// moment of each skip; without [settings] the defaults (15 s back, 30 s
/// ahead) apply.
///
/// Every next/previous command from the system follows the "headset buttons"
/// setting, read at each press: [click] with `MediaButton.next` / `previous`
/// (headset keys, and on Android 8–12 the notification buttons), and
/// [skipToNext] / [skipToPrevious] (car and transport controls, which carry no
/// origin). "Skip seconds" (default): next = fast-forward, previous = rewind.
/// "Change episode": next = the next queued episode through [queue] (nothing
/// if the queue is empty), previous = restart the current episode.
///
/// With [nextTrackControl] (Android only) and a non-empty queue the
/// notification shows the [nextEpisodeControl]; its custom action
/// ([nextEpisodeActionName]) always plays the next queued episode, whatever the
/// setting.
///
/// With [bookmarkControl] (Android only) the notification also shows the
/// [bookmarkMediaControl]; its custom action ([bookmarkActionName]) calls
/// [onBookmark], which saves a bookmark at the current position. A failure is
/// swallowed: a system button must not throw.
class EpisodeAudioHandler extends audio.BaseAudioHandler
    with audio.SeekHandler {
  EpisodeAudioHandler(
    this._player, {
    required this._flush,
    this._settings,
    this._queue,
    this._nextTrackControl = false,
    this._bookmarkControl = false,
    this._onBookmark,
  }) {
    _publish(_player.state);
    _sub = _player.states.listen(_publish);
    _queueSub = _queue?.hasNextChanges.listen((_) => _publish(_player.state));
  }

  final EpisodePlayer _player;
  final Future<void> Function() _flush;
  final PlaybackSettingsRepository? _settings;
  final QueueAdvancer? _queue;
  final bool _nextTrackControl;
  final bool _bookmarkControl;
  final Future<void> Function()? _onBookmark;
  late final StreamSubscription<PlaybackState> _sub;
  StreamSubscription<bool>? _queueSub;

  bool get _queued => _queue?.hasNext ?? false;

  void _publish(PlaybackState state) {
    final item = mediaItemFor(state);
    // Position moves on every tick but is not part of the item: only a
    // change of what the system shows (a new chapter title, a duration that
    // became known) is published. `MediaItem ==` compares the id alone.
    if (!_sameItem(item, mediaItem.value)) mediaItem.add(item);
    playbackState.add(
      playbackStateFor(
        state,
        nextControl: _nextTrackControl && _queued,
        bookmarkControl: _bookmarkControl,
      ),
    );
  }

  static bool _sameItem(audio.MediaItem? a, audio.MediaItem? b) =>
      a == b &&
      (a == null ||
          (a.title == b!.title &&
              a.album == b.album &&
              a.artist == b.artist &&
              a.artUri == b.artUri &&
              a.duration == b.duration));

  /// Stops mirroring the player.
  Future<void> dispose() async {
    await _sub.cancel();
    await _queueSub?.cancel();
  }

  bool get _loaded => _player.state.episode != null;

  @override
  Future<void> play() async {
    if (_loaded) await _player.resume();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.pause();
    await _flush();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  Future<PlaybackSettings> _currentSettings() async {
    final settings = _settings;
    if (settings == null) return const PlaybackSettings();
    try {
      return await settings.watch().first;
    } catch (_) {
      return const PlaybackSettings();
    }
  }

  Future<void> _skip({required bool forward}) async {
    if (!_loaded) return;
    final settings = await _currentSettings();
    if (!_loaded) return;
    final delta = forward
        ? settings.skipForwardDuration
        : -settings.skipBackDuration;
    final state = _player.state;
    await _player.seek(skipBy(state.position, delta, state.duration));
  }

  @override
  Future<void> rewind() => _skip(forward: false);

  @override
  Future<void> fastForward() => _skip(forward: true);

  /// Plays the next queued episode; nothing if there is none.
  Future<void> _nextEpisode() async {
    try {
      await _queue?.playNext();
    } catch (_) {
      // A system button must not throw; the queue just did not advance.
    }
  }

  Future<void> _headsetNext() async {
    final settings = await _currentSettings();
    if (settings.headsetButtons == HeadsetButtonsMode.episode) {
      await _nextEpisode();
    } else {
      await _skip(forward: true);
    }
  }

  Future<void> _headsetPrevious() async {
    final settings = await _currentSettings();
    if (settings.headsetButtons == HeadsetButtonsMode.episode) {
      if (_loaded) await _player.seek(Duration.zero);
    } else {
      await _skip(forward: false);
    }
  }

  @override
  Future<void> click([audio.MediaButton button = audio.MediaButton.media]) =>
      switch (button) {
        audio.MediaButton.next => _headsetNext(),
        audio.MediaButton.previous => _headsetPrevious(),
        audio.MediaButton.media => super.click(button),
      };

  @override
  Future<void> skipToPrevious() => _headsetPrevious();

  @override
  Future<void> skipToNext() => _headsetNext();

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (name == nextEpisodeActionName) {
      await _nextEpisode();
    } else if (name == bookmarkActionName) {
      try {
        await _onBookmark?.call();
      } catch (_) {
        // A system button must not throw; the bookmark was just not saved.
      }
    }
  }
}
