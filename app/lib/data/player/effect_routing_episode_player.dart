import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/platform_services.dart';
import '../../domain/download_manager.dart';
import '../../domain/episode_player.dart';
import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/playback_effects.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_effects.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/radio_station.dart';
import 'just_audio_episode_player.dart';
import 'playback_engine.dart';

/// [EpisodePlayer] that picks the audio engine per episode.
///
/// The effects engine plays an episode when the platform has the native
/// engine (iOS and macOS: their standard engine cannot process audio), the
/// episode is downloaded
/// (a local file) and an effect is on (a trim level, or boost). Everything
/// else plays on the standard engine, exactly as without this class.
///
/// All playback logic (intro and outro, speed, chapters, start position)
/// stays in one [JustAudioEpisodePlayer] core, which is built over the
/// standard engine and runs on whichever engine is chosen. When the effects
/// change while an episode plays, the core hands the episode over to the other
/// engine at the current source position: the load, skip, seek and speed
/// counters carry on, so the history and the statistics see no restart.
///
/// When the effects engine cannot play an episode (its file vanished, or it
/// cannot be opened), the core falls back to the standard engine and says so
/// in [PlaybackState.effectsUnavailable]. The router then stops choosing the
/// effects engine for that episode (no hand-over when the effects change, no
/// retry on a replay) until another episode is chosen.
///
/// This class owns [core] and [effects]: [dispose] closes both.
class EffectRoutingEpisodePlayer implements EpisodePlayer, ReloadsPaused {
  EffectRoutingEpisodePlayer({
    required JustAudioEpisodePlayer core,
    required this._effects,
    required PlaybackEffectsSource effectsSource,
    this._localFiles,
    this._follower,
    bool Function()? nativeEngine,
  }) : _core = core,
       _standard = core.engine,
       _source = effectsSource,
       _nativeEngine =
           nativeEngine ??
           (() =>
               platformServicesFor(defaultTargetPlatform).nativeAudioEngine) {
    _sub = _source.changes.listen(_onEffects);
    _stateSub = _core.states.listen(_onState);
  }

  final JustAudioEpisodePlayer _core;
  final PlaybackEngine _standard;
  final PlaybackEngine _effects;
  final PlaybackEffectsSource _source;
  final LocalEpisodeFiles? _localFiles;

  /// Told which podcast is chosen for, so [_source] has its own effects.
  final PodcastEffectsFollower? _follower;
  final bool Function() _nativeEngine;
  late final StreamSubscription<PlaybackEffects> _sub;
  late final StreamSubscription<PlaybackState> _stateSub;
  var _disposed = false;

  /// The episode the effects engine failed on; it plays on the standard
  /// engine until another one is chosen.
  String? _failedEpisode;

  /// Identifies the latest request that chooses an engine; older ones give
  /// up.
  var _request = 0;

  /// True while a request is looking up the file.
  var _choosing = false;

  /// Whether the loaded episode plays from a local file.
  var _local = false;

  @override
  PlaybackState get state => _core.state;

  @override
  Stream<PlaybackState> get states => _core.states;

  static String _key(Podcast? podcast, Episode? episode) =>
      '${podcast == null ? '' : normalizeFeedUrl(podcast.feedUrl)}|'
      '${episode?.guid}';

  bool _wantsEffects(bool local, String episode) =>
      _nativeEngine() &&
      local &&
      _source.current.active &&
      episode != _failedEpisode;

  PlaybackEngine _engineFor(bool local, String episode) =>
      _wantsEffects(local, episode) ? _effects : _standard;

  void _onState(PlaybackState s) {
    if (s.effectsUnavailable && s.episode != null) {
      _failedEpisode = _key(s.podcast, s.episode);
    }
  }

  Future<bool> _isDownloaded(Podcast podcast, Episode episode) async {
    final files = _localFiles;
    if (files == null) return false;
    try {
      return await files.localPath(podcast.feedUrl, episode.guid) != null;
    } catch (_) {
      return false;
    }
  }

  /// Chooses the engine for [episode]; false when a newer request replaced
  /// this one meanwhile (nothing must start then).
  Future<bool> _choose(Podcast podcast, Episode episode) async {
    final request = ++_request;
    _choosing = true;
    await _follower?.follow(podcast.feedUrl);
    final local = await _isDownloaded(podcast, episode);
    if (request != _request || _disposed) return false;
    _choosing = false;
    _local = local;
    final key = _key(podcast, episode);
    if (key != _failedEpisode) _failedEpisode = null;
    _core.selectEngine(_engineFor(local, key));
    return true;
  }

  /// Holds a file of My files while the engine is chosen: the choice reads its
  /// path before the core player has pinned it, and the automatic deletion
  /// must not take it in that gap. The returned function releases the hold
  /// (once); call it after the core has pinned the episode.
  ///
  /// [refused] is true when the file is being deleted: nothing is held, and the
  /// request must not choose an engine (that reads the path): the core player
  /// refuses it too and reports the file unavailable.
  ({void Function() release, bool refused}) _hold(
    Podcast podcast,
    Episode episode,
  ) {
    final files = _localFiles;
    if (files == null || !isLocalFeedUrl(podcast.feedUrl)) {
      return (release: () {}, refused: false);
    }
    if (!files.pin(podcast.feedUrl, episode.guid)) {
      return (release: () {}, refused: true);
    }
    var released = false;
    return (
      release: () {
        if (released) return;
        released = true;
        files.unpin(podcast.feedUrl, episode.guid);
      },
      refused: false,
    );
  }

  /// A request whose file cannot be pinned: older choices give up and the core
  /// player is asked, so it publishes the error state (no lookup here).
  Future<void> _refuse(Future<void> Function() ask) {
    _request++;
    _choosing = false;
    return ask();
  }

  @override
  Future<void> play(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  }) async {
    final hold = _hold(podcast, episode);
    final release = hold.release;
    try {
      if (hold.refused) {
        await _refuse(
          () => _core.play(podcast, episode, exactStart: exactStart),
        );
        return;
      }
      if (!await _choose(podcast, episode)) return;
      // The core pins before its first await: the hold can go once it has.
      final loading = _core.play(podcast, episode, exactStart: exactStart);
      release();
      await loading;
    } finally {
      release();
    }
  }

  /// A station is a stream, never a local file: it always plays on the
  /// standard engine, whatever the effects say.
  @override
  Future<void> playStation(RadioStation station) async {
    // Invalidates a request still choosing an engine for an episode.
    _request++;
    _choosing = false;
    _local = false;
    _core.selectEngine(_standard);
    await _core.playStation(station);
  }

  /// Starts [episode] at [at] (source time), on the engine the rule picks.
  Future<void> startAt(Podcast podcast, Episode episode, Duration at) async {
    final hold = _hold(podcast, episode);
    final release = hold.release;
    try {
      if (hold.refused) {
        await _refuse(() => _core.startAt(podcast, episode, at));
        return;
      }
      if (!await _choose(podcast, episode)) return;
      final loading = _core.startAt(podcast, episode, at);
      release();
      await loading;
    } finally {
      release();
    }
  }

  void _onEffects(PlaybackEffects _) {
    final s = _core.state;
    // Nothing playable, or the next play chooses anyway.
    if (_disposed || _choosing || s.episode == null || s.completed) return;
    final wanted = _engineFor(_local, _key(s.podcast, s.episode));
    if (identical(wanted, _core.engine)) {
      // Same engine: the live file takes the new effects without a reload.
      if (wanted is LiveEffectsEngine) unawaited(_applyLive(wanted));
      return;
    }
    unawaited(_core.handOver(wanted));
  }

  /// Pushes the new effects to the live engine. When it cannot take them the
  /// episode goes on at the standard engine, like any other effects failure
  /// (unless another load replaced the one the effects were pushed for: a
  /// late failure is not about the episode that plays now).
  Future<void> _applyLive(LiveEffectsEngine engine) async {
    final loadId = _core.state.loadId;
    final key = _key(_core.state.podcast, _core.state.episode);
    try {
      await engine.applyEffects();
    } catch (_) {
      final s = _core.state;
      if (_disposed ||
          !identical(_core.engine, engine) ||
          s.loadId != loadId ||
          _key(s.podcast, s.episode) != key) {
        return;
      }
      try {
        await _core.fallBackToStandardEngine();
      } catch (_) {
        // The core reports its own failures through the state.
      }
    }
  }

  @override
  Future<void> pause() => _core.pause();

  @override
  Future<void> unload() {
    // A choice of engine in flight gives up: nothing starts after this.
    _request++;
    _choosing = false;
    return _core.unload();
  }

  @override
  Future<void> resume() => _core.resume();

  /// The same engine rebuilds the source, paused: a reset of the media
  /// services loses what the engines hold, not the choice between them.
  @override
  Future<void> reloadPaused([Future<void>? after]) => _core.reloadPaused(after);

  @override
  Future<void> seek(Duration position) => _core.seek(position);

  @override
  Future<void> setSpeed(double speed) => _core.setSpeed(speed);

  @override
  Future<void> setVolume(double volume) => _core.setVolume(volume);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _request++;
    await _sub.cancel();
    await _stateSub.cancel();
    // The core disposes the engine it runs on; the other one is ours.
    final other = identical(_core.engine, _standard) ? _effects : _standard;
    await _core.dispose();
    await other.dispose();
  }
}
