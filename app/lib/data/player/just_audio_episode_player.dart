import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../../domain/chapter.dart';
import '../../domain/download_manager.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'playback_mapping.dart';

/// [EpisodePlayer] over just_audio. Foreground playback only.
///
/// With [states], an episode starts where it was left (from zero when it was
/// played). Saving progress is not done here: see `ListeningProgressTracker`.
///
/// With [localFiles], a downloaded episode plays from its local file (offline
/// works); when the file is gone, or cannot be opened, it streams as usual.
///
/// With [podcastSettings] (S10), the loaded podcast's own settings apply:
/// its speed wins over the global one (now and whenever either changes), an
/// episode that starts from zero seeks past the intro, and reaching the last
/// outro seconds reports the episode completed, as a natural end does (the
/// progress tracker, the queue, the sleep timer and delete-after-listening
/// all follow that state).
///
/// With [chapters] (S8), the chapters of the loaded episode are looked up
/// while it loads and join [PlaybackState.chapters] when found; playback
/// never waits for them and a failed lookup only means no chapters.
class JustAudioEpisodePlayer implements EpisodePlayer {
  JustAudioEpisodePlayer({
    AudioPlayer? audio,
    this._states,
    this._localFiles,
    this._podcastSettings,
    this._chapters,
  }) : _audio = audio ?? AudioPlayer() {
    _subs = [
      _audio.playerStateStream.listen(
        (s) => _audioUpdate(
          (state) => applyProcessing(
            state,
            playing: s.playing,
            processing: s.processingState,
          ),
        ),
        onError: _fail,
      ),
      _audio.positionStream.listen(
        (p) => _audioUpdate((state) => state.copyWith(position: p)),
        onError: _fail,
      ),
      _audio.durationStream.listen((d) {
        // Only the audio's own duration confirms the length of this source.
        if (_sourceLoading) _confirm(d);
        _audioUpdate(
          (state) => state.copyWith(
            duration: resolveDuration(state.episode?.duration, d),
          ),
        );
      }, onError: _fail),
      _audio.playbackEventStream.listen((_) {}, onError: _audioFail),
      // just_audio reports playback failures as data events here.
      _audio.errorStream.listen(_audioFail, onError: _audioFail),
    ];
  }

  final AudioPlayer _audio;
  final EpisodeStateRepository? _states;
  final LocalEpisodeFiles? _localFiles;
  final PodcastPlaybackSettingsRepository? _podcastSettings;
  final EpisodeChapters? _chapters;
  late final List<StreamSubscription<Object?>> _subs;
  final _changes = StreamController<PlaybackState>.broadcast();
  PlaybackState _state = PlaybackState.idle;
  var _disposed = false;

  /// The episode held through [LocalEpisodeFiles.pin]: the last one asked to
  /// play, until a different one replaces it or the player is disposed.
  (Uri, String)? _pinned;

  /// The global speed: used by every episode whose podcast has none of its own.
  var _globalSpeed = defaultSpeed;

  /// The speed the audio player last acknowledged.
  var _appliedSpeed = defaultSpeed;

  /// Keeps the platform's speed writes one at a time, in order.
  Future<void> _speedWrites = Future.value();

  /// The duration of the current source as the audio reported it (or the
  /// load returned); null while unknown or for a live stream. The feed's
  /// duration is only a stand-in for display and never decides an outro.
  Duration? _confirmedDuration;

  /// The settings of the loaded episode's podcast; the defaults before they
  /// are read and when nothing is stored.
  var _podcast = const PodcastPlaybackSettings();
  StreamSubscription<PodcastPlaybackSettings>? _podcastSub;
  Completer<PodcastPlaybackSettings>? _podcastFirst;

  /// The completion latch of a synthetic end: the outro of the loaded episode
  /// was reached, so the episode counts as completed until another load. A
  /// load never starts audio once the episode is completed, by this latch or
  /// by the audio's own end.
  var _outroReached = false;

  /// Identifies the latest [play] call; older loads are ignored.
  var _generation = 0;

  /// True once the latest [play] has handed its URL to the audio player. Until
  /// then the audio streams still describe the previous source and are ignored.
  var _sourceLoading = false;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get states => _changes.stream;

  void _set(PlaybackState next) {
    if (_disposed) return;
    _state = next;
    _changes.add(next);
  }

  /// Ignores late events while nothing is loaded.
  void _update(PlaybackState Function(PlaybackState) change) {
    if (_state.episode == null) return;
    _set(change(_state));
  }

  /// [_update] for events of the audio player: only once this episode's own
  /// source is loading.
  void _audioUpdate(PlaybackState Function(PlaybackState) change) {
    if (!_sourceLoading) return;
    _update((state) {
      final next = change(state);
      // Once the outro was reached the episode stays completed, whatever the
      // audio reports while it stops.
      return _outroReached
          ? next.copyWith(completed: true, playing: false)
          : next;
    });
    _checkOutro();
  }

  /// The point from which the loaded episode counts as finished, or null when
  /// the outro does not apply: the podcast has none, the duration is unknown,
  /// or it leaves no listenable content between the intro and the outro
  /// (the duration must exceed intro + outro).
  Duration? get _outroPoint {
    final outro = _podcast.skipOutro;
    final duration = _confirmedDuration;
    if (outro <= Duration.zero ||
        duration == null ||
        duration <= _podcast.skipIntro + outro) {
      return null;
    }
    return duration - outro;
  }

  void _confirm(Duration? duration) {
    if (duration != null && duration > Duration.zero) {
      _confirmedDuration = duration;
    }
  }

  /// Reports the episode completed when playback is inside the outro (see
  /// [_outroPoint]). Audio stops, like at the end.
  ///
  /// [position] and [ignoreLoading] let a load that has just settled check
  /// where it is about to start, before the audio reports anything.
  void _checkOutro({Duration? position, bool ignoreLoading = false}) {
    final s = _state;
    final point = _outroPoint;
    if (_outroReached ||
        point == null ||
        s.episode == null ||
        s.completed ||
        (s.loading && !ignoreLoading) ||
        s.error != null ||
        (position ?? s.position) < point) {
      return;
    }
    _outroReached = true;
    // What was left of the episode is what the outro skip saved (the
    // position, not the point: a seek into the zone saves less).
    final duration = _confirmedDuration!;
    final left = duration - (position ?? s.position);
    _set(
      s.copyWith(
        completed: true,
        playing: false,
        skipped: left > Duration.zero ? s.skipped + left : null,
      ),
    );
    unawaited(_audio.pause().catchError((Object _) {}));
  }

  void _audioFail(Object error, [StackTrace? stack]) {
    if (_sourceLoading) _fail(error, stack);
  }

  void _fail(Object error, [StackTrace? _]) {
    if (error is PlayerInterruptedException) return;
    _update(
      (s) =>
          s.copyWith(error: errorFrom(error), playing: false, loading: false),
    );
  }

  @override
  Future<void> play(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  }) => _load(podcast, episode, exactStart: exactStart);

  /// Loads and starts [episode]. With [resumeAt] it starts there instead of
  /// at the saved position, and never skips the intro (a normal load that
  /// continues where the user is). With [exactStart] the saved position is
  /// the start, even zero: the intro is not skipped either.
  Future<void> _load(
    Podcast podcast,
    Episode episode, {
    Duration? resumeAt,
    bool exactStart = false,
  }) async {
    // A closed player takes no new request (and so pins nothing).
    if (_disposed) return;
    final generation = ++_generation;
    _pin(podcast, episode);
    _sourceLoading = false;
    _outroReached = false;
    _confirmedDuration = null;
    _dropPodcastWatch();
    _podcast = const PodcastPlaybackSettings();
    // The previous episode must not keep playing while the new one is read.
    unawaited(_audio.pause().catchError((Object _) {}));
    _set(
      PlaybackState(
        loadId: generation,
        speed: _appliedSpeed,
        podcast: podcast,
        episode: episode,
        playing: true,
        loading: true,
        duration: episode.duration,
      ),
    );
    try {
      final start = resumeAt ?? await _startPosition(podcast, episode);
      if (generation != _generation) return;
      final own = await _watchPodcast(podcast, generation);
      if (generation != _generation) return;
      _podcast = own;
      await _reconcileSpeed();
      if (generation != _generation) return;
      if (start > Duration.zero) _update((s) => s.copyWith(position: start));
      final initial = start > Duration.zero ? start : null;
      final local = await _localPath(podcast, episode);
      if (generation != _generation) return;
      unawaited(_loadChapters(generation, podcast, episode));
      _sourceLoading = true;
      var loaded = false;
      Duration? loadedDuration;
      if (local != null) {
        try {
          loadedDuration = await _audio.setFilePath(
            local,
            initialPosition: initial,
          );
          loaded = true;
        } catch (_) {
          // The file cannot be opened: stream the episode instead. What the
          // failed attempt reported (its duration) is discarded: only the
          // stream's own confirmation counts from here.
          if (generation != _generation) return;
          _confirmedDuration = null;
          _update((s) => s.copyWith(clearError: true));
        }
        if (generation != _generation) return;
      }
      if (!loaded) {
        loadedDuration = await _audio.setUrl(
          episode.enclosure.url.toString(),
          initialPosition: initial,
        );
        if (generation != _generation) return;
      }
      // Settle where the load is about to start: the source's own duration,
      // then the outro, before any audio starts. An episode that is already
      // completed (the outro, or the audio's own end) is never started.
      _confirm(loadedDuration);
      _checkOutro(position: start, ignoreLoading: true);
      if (_outroReached || _state.completed) return;
      // Only an episode that starts from zero skips its intro: resuming a
      // saved position never does.
      if (start == Duration.zero && resumeAt == null && !exactStart) {
        await _skipIntro(generation, loadedDuration);
        if (generation != _generation) return;
      }
      if (_outroReached || _state.completed) return;
      _startPlayback();
    } catch (e, st) {
      if (generation != _generation) return;
      _fail(e, st);
    }
  }

  /// Looks up the chapters of [episode] and adds them to the state, unless
  /// another episode was loaded meanwhile. Nothing here fails playback.
  Future<void> _loadChapters(
    int generation,
    Podcast podcast,
    Episode episode,
  ) async {
    final finder = _chapters;
    if (finder == null) return;
    try {
      final found = await finder.load(podcast.feedUrl, episode);
      if (generation != _generation || found.isEmpty) return;
      _update((s) => s.copyWith(chapters: found));
    } catch (_) {
      // Chapters are optional.
    }
  }

  double get _effectiveSpeed => _podcast.speed ?? _globalSpeed;

  /// Reads the settings of [podcast] once and then keeps applying their
  /// changes while this load is the current one. The defaults when they
  /// cannot be read.
  Future<PodcastPlaybackSettings> _watchPodcast(
    Podcast podcast,
    int generation,
  ) {
    final repository = _podcastSettings;
    if (repository == null) {
      return Future.value(const PodcastPlaybackSettings());
    }
    final first = Completer<PodcastPlaybackSettings>();
    _podcastFirst = first;
    void firstValue(PodcastPlaybackSettings settings) {
      if (!first.isCompleted) first.complete(settings);
    }

    try {
      _podcastSub = repository.watch(podcast.feedUrl).listen((settings) {
        if (generation != _generation) return;
        if (!first.isCompleted) {
          first.complete(settings);
        } else {
          _onPodcastSettings(settings);
        }
      }, onError: (Object _) => firstValue(const PodcastPlaybackSettings()));
    } catch (_) {
      firstValue(const PodcastPlaybackSettings());
    }
    return first.future;
  }

  void _dropPodcastWatch() {
    final sub = _podcastSub;
    _podcastSub = null;
    if (sub != null) unawaited(sub.cancel());
    final first = _podcastFirst;
    _podcastFirst = null;
    if (first != null && !first.isCompleted) {
      first.complete(const PodcastPlaybackSettings());
    }
  }

  /// The loaded podcast's settings changed: apply the speed now, and check
  /// the outro (a longer one may already cover the position).
  void _onPodcastSettings(PodcastPlaybackSettings settings) {
    _podcast = settings;
    unawaited(_reconcileSpeed());
    _checkOutro();
  }

  /// Seeks past the intro of the loaded podcast, when there is one and it
  /// ends before the outro starts (or the duration is not known). A failing
  /// seek only means the episode starts from the beginning.
  Future<void> _skipIntro(int generation, Duration? loadedDuration) async {
    final intro = _podcast.skipIntro;
    if (intro <= Duration.zero) return;
    final duration = loadedDuration ?? _confirmedDuration;
    if (duration != null && intro >= duration - _podcast.skipOutro) return;
    try {
      await _audio.seek(intro);
    } catch (_) {
      return;
    }
    if (generation != _generation) return;
    _update((s) => s.copyWith(position: intro, skipped: s.skipped + intro));
  }

  /// Where to start: the saved position, zero for a played episode or when
  /// the state cannot be read.
  Future<Duration> _startPosition(Podcast podcast, Episode episode) async {
    final states = _states;
    if (states == null) return Duration.zero;
    try {
      final saved = await states.get(podcast.feedUrl, episode.guid);
      return saved.played ? Duration.zero : saved.position;
    } catch (_) {
      return Duration.zero;
    }
  }

  /// Holds [episode] for the downloads (they never delete it automatically
  /// while it is held) before its file is looked up, and releases the one it
  /// replaces. The new one goes first: releasing never runs a deletion that
  /// was waiting for the same episode.
  void _pin(Podcast podcast, Episode episode) {
    final files = _localFiles;
    if (files == null) return;
    final key = (normalizeFeedUrl(podcast.feedUrl), episode.guid);
    final old = _pinned;
    if (old == key) return;
    _pinned = key;
    files.pin(key.$1, key.$2);
    if (old != null) files.unpin(old.$1, old.$2);
  }

  /// The downloaded file of the episode, null when it is not downloaded or
  /// the lookup fails.
  Future<String?> _localPath(Podcast podcast, Episode episode) async {
    final files = _localFiles;
    if (files == null) return null;
    try {
      return await files.localPath(podcast.feedUrl, episode.guid);
    } catch (_) {
      return null;
    }
  }

  /// Completes when playback stops, so it is not awaited.
  void _startPlayback() => unawaited(_audio.play().catchError(_fail));

  /// Runs a player command, turning a failure into [PlaybackState.error].
  Future<void> _guard(Future<void> Function() command) async {
    try {
      await command();
    } catch (e, st) {
      _fail(e, st);
    }
  }

  @override
  Future<void> pause() => _guard(_audio.pause);

  @override
  Future<void> resume() {
    final podcast = _state.podcast;
    final episode = _state.episode;
    if (podcast != null && episode != null) {
      if (_outroReached) {
        // The outro counted the episode as finished. Still inside it: play
        // it again from the start (it counts as played). The user sought
        // back (or the outro changed): a normal load from where they are,
        // without the intro.
        // Either way the restart position is explicit (the saved state may
        // not have caught up with the completion) and the intro is bypassed.
        final point = _outroPoint;
        final position = _state.position;
        return _load(
          podcast,
          episode,
          resumeAt: point == null || position < point
              ? position
              : Duration.zero,
        );
      }
      if (_state.error != null) return play(podcast, episode);
    }
    _startPlayback();
    return Future.value();
  }

  @override
  Future<void> seek(Duration position) => _guard(() async {
    // The jump is published before the platform seek: just_audio reports the
    // target position before the seek completes, and that must not look like
    // playback to observers (the listening history counts playback).
    final before = _state.position;
    _update((s) => s.copyWith(position: position, seekCount: s.seekCount + 1));
    try {
      await _audio.seek(position);
    } catch (_) {
      // The platform never got there: put the position back, as another jump
      // so it is not taken for playback either.
      _update((s) => s.copyWith(position: before, seekCount: s.seekCount + 1));
      rethrow;
    }
    _checkOutro();
  });

  @override
  Future<void> setSpeed(double speed) {
    _globalSpeed = normalizeSpeed(speed);
    // The loaded podcast's own speed wins (the effective speed is what is
    // reconciled); the global one waits for the next episode of a podcast
    // without one.
    return _reconcileSpeed();
  }

  /// Brings the audio player to the latest requested speed
  /// ([_effectiveSpeed]), with the platform writes one at a time. An
  /// acknowledgement that no longer matches the request (the setting changed
  /// while it was in flight, or another episode loaded) never reaches the
  /// state: the loop writes the newest request instead. A failing write sets
  /// the error and stops.
  Future<void> _reconcileSpeed() {
    final run = _speedWrites.then((_) async {
      while (!_disposed) {
        final wanted = _effectiveSpeed;
        if (wanted == _appliedSpeed) {
          _update((s) => s.speed == wanted ? s : s.copyWith(speed: wanted));
          return;
        }
        try {
          await _audio.setSpeed(wanted);
        } catch (e, st) {
          _fail(e, st);
          return;
        }
        _appliedSpeed = wanted;
      }
    });
    _speedWrites = run;
    return run;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _generation++; // loads in flight give up
    _dropPodcastWatch();
    final held = _pinned;
    _pinned = null;
    if (held != null) _localFiles?.unpin(held.$1, held.$2);
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _audio.dispose();
    await _changes.close();
  }
}
