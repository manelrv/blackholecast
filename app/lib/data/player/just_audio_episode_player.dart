import 'dart:async';
import 'dart:math' show min;

import 'package:just_audio/just_audio.dart';

import '../../domain/chapter.dart';
import '../../domain/download_manager.dart';
import '../../domain/episode_player.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/network_status.dart';
import '../../domain/playback_settings.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_effects.dart';
import '../../domain/podcast_playback_settings.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/radio_station.dart';
import '../../domain/recent_errors.dart';
import '../../domain/sponsor_chapters.dart';
import '../errors/error_kind.dart';
import 'just_audio_engine.dart';
import 'native_effects_engine.dart' show NativeEngineError;
import 'playback_engine.dart';
import 'playback_mapping.dart';
import 'stream_resolver.dart';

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
///
/// With the podcast's skip-sponsor-chapters setting on (D23, S2), playing
/// into a chapter whose title is a sponsor word jumps to its end (see
/// [_checkSponsor]); the jump is in [PlaybackState.sponsorSkip] and
/// [PlaybackState.skipped] (and counts as skipped time only, never as
/// listened). A seek, a chapter tap, a resume or the intro skip that lands
/// inside a sponsor chapter stays there, and so does an Undo (a seek back to
/// its start): that chapter is not skipped again in this load. A sponsor
/// chapter that runs to the end of the episode (or into the outro) ends the
/// episode like the outro does; that jump has no Undo.
///
/// A radio station ([playStation]) is a live item and takes its own path (see
/// [_startLive]): no start position, duration, seek, intro or outro, no
/// chapters, no pin and no completion. A stream that ends or fails is
/// reconnected after each wait of [liveDelays], then the error shows.
class JustAudioEpisodePlayer implements EpisodePlayer, ReloadsPaused {
  /// [engine] is the audio seam; without it [audio] (or a new just_audio
  /// player) is wrapped in a [JustAudioEngine].
  JustAudioEpisodePlayer({
    AudioPlayer? audio,
    PlaybackEngine? engine,
    this._states,
    this._localFiles,
    this._podcastSettings,
    this._chapters,
    this._effectsFollower,
    this._network,
    this._recentErrors,
    StreamResolver? streamResolver,
    this.liveDelays = liveReconnectDelays,
  }) : _engine = engine ?? JustAudioEngine(audio: audio),
       _streamResolver = streamResolver ?? StreamResolver() {
    _standard = _engine;
    _subscribe();
    _networkSub = _network?.watch().listen((type) {
      final wasOffline = _offline;
      _offline = type == NetworkType.none;
      // Back online: the engine plays real audio from where its clock
      // crept to, so go back at once.
      if (wasOffline && !_offline) unawaited(_rewindStall());
    }, onError: (Object _) {});
  }

  void _subscribe() {
    final engine = _engine;
    _subs = [
      engine.statuses.listen((s) {
        if (_station != null) return _onLiveStatus(s);
        _audioUpdate((state) {
          // An end reported before the audio started is no end (I29).
          final done = s.completed && state.audioStarted;
          return state.copyWith(
            playing: s.playing && !done,
            completed: done,
            loading: s.loading,
          );
        });
      }, onError: _fail),
      engine.bufferedPositions.listen((b) {
        _buffered = b;
        if (_watchStart) _bufferedBase ??= b;
        if (_sourceLoading) _noteAudioStarted(buffering: true);
      }, onError: _fail),
      engine.positions.listen((p) {
        // A live stream has no position.
        if (_station != null) return;
        _enginePosition = p;
        // AVPlayer advances its clock while a stalled stream plays nothing.
        if (_state.stalled && _offline) return;
        _audioUpdate((state) => state.copyWith(position: p));
      }, onError: _fail),
      engine.durations.listen((d) {
        if (_station != null) return;
        // Only the audio's own duration confirms the length of this source.
        if (_sourceLoading) _confirm(d);
        _audioUpdate(
          (state) => state.copyWith(
            duration: resolveDuration(state.episode?.duration, d),
          ),
        );
      }, onError: _fail),
      engine.trimmed.listen(_onTrimmed, onError: _fail),
      // Playback failures reported out of band.
      engine.errors.listen(_audioFail, onError: _audioFail),
    ];
  }

  PlaybackEngine _engine;

  /// The engine the player was built over: where a failed alternative falls
  /// back to.
  late final PlaybackEngine _standard;
  final EpisodeStateRepository? _states;
  final LocalEpisodeFiles? _localFiles;
  final PodcastPlaybackSettingsRepository? _podcastSettings;
  final EpisodeChapters? _chapters;
  final NetworkStatus? _network;

  /// Where each error the player publishes is recorded, as a type name and
  /// code only (S15).
  final RecentErrorStore? _recentErrors;

  /// What [_recordError] last recorded, until the error clears: the same error
  /// shown again (a repeated reconnect failure) is one event.
  String? _recordedError;

  /// Records [error], the cause of an error the player is about to publish,
  /// once per distinct error event (see [_recordedError]).
  void _recordError(Object error) {
    final store = _recentErrors;
    if (store == null) return;
    // Recording is best effort: whatever it does, the error is published.
    try {
      final (:kind, :code) = errorKindAndCode(error);
      final key = '$kind $code';
      if (key == _recordedError) return;
      _recordedError = key;
      unawaited(
        store
            .record(source: ErrorSource.player, kind: kind, code: code)
            .catchError((Object _) {}),
      );
    } catch (_) {}
  }

  final StreamResolver _streamResolver;

  /// The waits between the automatic reconnects of a live stream; its length
  /// is the number of attempts. A lost episode stream uses the same waits
  /// while online, then keeps the last one (see [_scheduleRetry]).
  final List<Duration> liveDelays;

  /// Told which podcast plays, before its source loads, so the engine's
  /// effects are the podcast's own (see `PodcastEffects`).
  final PodcastEffectsFollower? _effectsFollower;
  late List<StreamSubscription<Object?>> _subs;
  final _changes = StreamController<PlaybackState>.broadcast();
  PlaybackState _state = PlaybackState.idle;
  var _disposed = false;

  /// Fires [audioStartTimeout] after the play request of a streamed load; see
  /// [_armStartTimeout].
  Timer? _startTimer;

  Timer? _resumeDeadline;

  /// True once the loaded stream reported playing without loading: loading
  /// before that is the start, not a stall.
  var _playedSinceLoad = false;

  StreamSubscription<NetworkType>? _networkSub;
  var _offline = false;

  /// Ends the stall [stallHold] after the last loading report.
  Timer? _stallTimer;

  /// The engine's latest position, also while [PlaybackState.stalled] keeps
  /// the published one still.
  var _enginePosition = Duration.zero;

  /// The position where the current stall began, and the engine's position at
  /// its latest loading report.
  var _stallStart = Duration.zero;
  var _stallEnd = Duration.zero;
  StreamSubscription<NetworkType>? _reconnect;

  /// The next automatic retry of a lost episode stream while the device is
  /// online, and how many have run since the connection was lost.
  Timer? _retry;
  var _retryAttempt = 0;

  /// True while the latest load is a streamed one whose audio has not really
  /// started: the start timeout applies to it.
  var _watchStart = false;

  /// True once the streamed source the engine runs has latched its start;
  /// a hand-over of such a source needs no new start. False for a local file.
  var _streamStarted = false;

  /// True once the start timeout stopped the current source: it is dead, and
  /// any play intent must load it again instead of playing it.
  var _abandoned = false;

  /// How far the engine has buffered the running load.
  var _buffered = Duration.zero;

  /// The first buffered position the engine reported for the running load.
  /// iOS reports the start (or seek) position as buffered before any byte
  /// arrives, so only growth past it counts as data (I28).
  Duration? _bufferedBase;

  /// Where the running load started (its start or resume position).
  var _loadStart = Duration.zero;

  /// Data buffered this far past the playhead counts as the audio arriving.
  static const _startLead = Duration(seconds: 1);

  /// The episode held through [LocalEpisodeFiles.pin]: the last one asked to
  /// play, until a different one replaces it or the player is disposed.
  (Uri, String)? _pinned;

  /// The global speed: used by every episode whose podcast has none of its own.
  var _globalSpeed = defaultSpeed;

  /// The speed the engine last acknowledged.
  var _appliedSpeed = defaultSpeed;

  /// The speed each engine was last given (a new engine starts at 1.0).
  final _engineSpeeds = <PlaybackEngine, double>{};

  /// The output volume asked for (see [setVolume]) and what each engine was
  /// last told, so an engine chosen later gets it too.
  var _volume = 1.0;
  final _engineVolumes = <PlaybackEngine, double>{};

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

  // Completes when the player is disposed: a reload waiting for its session
  // is released.
  final _released = Completer<void>();

  /// A paused reload (see [reloadPaused]) is in force: the outro does not
  /// complete the episode until it plays or moves again.
  var _holdOutro = false;

  /// Identifies the latest [play] call; older loads are ignored.
  var _generation = 0;

  /// Trimmed time carried over from earlier engines of the same load.
  var _trimBase = Duration.zero;

  /// How the latest load was asked, to repeat it on another engine.
  Duration? _lastResumeAt;
  var _lastExactStart = false;

  /// The latest playback intent: a load starts audio only if this still holds
  /// when it settles, so a pause issued while loading wins.
  var _wantPlaying = true;

  /// Identifies the chapter lookup of the latest non-hand-over load: a
  /// hand-over keeps it valid. [_chaptersStarted] tells it was started.
  var _chaptersLoad = 0;
  var _chaptersStarted = false;

  /// Sponsor spans (by start) that are not skipped any more in this load:
  /// already jumped over, or landed in by a seek or a resume.
  final _sponsorHandled = <Duration>{};

  /// True from the start of an episode that begins from zero until the first
  /// seek: whatever is reached is reached by playing.
  var _fresh = false;

  /// Counts the sponsor jumps of this player.
  var _sponsorSerial = 0;

  /// True once the latest load has its source in the engine.
  var _sourceLoadedOnce = false;

  /// True once the latest [play] has handed its URL to the audio player. Until
  /// then the audio streams still describe the previous source and are ignored.
  var _sourceLoading = false;

  /// The station playing, null for an episode.
  RadioStation? _station;

  /// Reconnects the current live stream has used since it last played steadily.
  var _liveAttempt = 0;

  /// Gives a live load (or a rebuffer) [audioStartTimeout] to play before it
  /// counts as dropped.
  Timer? _liveDeadline;

  /// Waits [liveDelays] before the next reconnect; non-null while one is
  /// pending.
  Timer? _liveBackoff;

  /// Resets [_liveAttempt] once the stream has played for [liveStableAfter].
  Timer? _liveStable;
  StreamSubscription<String?>? _icySub;

  /// True from the creation of [_icySub] until the microtasks queued with it
  /// have run: a title delivered then is the engine replaying its last value
  /// to a new listener (just_audio does), not one of this load's stream.
  bool _icyReplaying = false;
  int _icyListen = 0;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get states => _changes.stream;

  void _set(PlaybackState next) {
    if (_disposed) return;
    // Preparing a source can report paused or ready before play actually
    // starts. Keep the reconnect state until the new source is playing audio.
    if (next.waitingForNetwork &&
        (next.completed ||
            (_sourceLoadedOnce &&
                next.playing &&
                !next.loading &&
                next.audioStarted))) {
      _clearReconnectWatch();
      next = next.copyWith(waitingForNetwork: false);
    }
    next = _trackStall(next);
    final finish = next.episode == null ? null : _outroPoint;
    if (finish != next.finishAt) {
      next = finish == null
          ? next.copyWith(clearFinishAt: true)
          : next.copyWith(finishAt: finish);
    }
    if (next.error == null) _recordedError = null;
    _state = next;
    _changes.add(next);
  }

  /// Sets [PlaybackState.stalled] on [next]: on at a loading report of a
  /// started stream that plays, off [stallHold] after the last one, or at
  /// once when that no longer holds.
  PlaybackState _trackStall(PlaybackState next) {
    final active =
        next.station == null &&
        next.streaming &&
        next.audioStarted &&
        next.playing &&
        !next.completed &&
        next.error == null;
    if (active && !next.loading) _playedSinceLoad = true;
    if (active && next.loading && _playedSinceLoad) {
      _stallTimer?.cancel();
      _stallTimer = null;
      if (!_state.stalled) _stallStart = _state.position;
      _stallEnd = _enginePosition;
      return next.stalled ? next : next.copyWith(stalled: true);
    }
    if (!active) {
      _stallTimer?.cancel();
      _stallTimer = null;
      return next.stalled ? next.copyWith(stalled: false) : next;
    }
    if (next.stalled) _stallTimer ??= Timer(stallHold, _endStall);
    return next;
  }

  /// The engine reported no loading for [stallHold]: playback is real again.
  /// An engine that crept forward through the stall played nothing there, so
  /// go back to where the audio stopped.
  void _endStall() {
    _stallTimer = null;
    if (_disposed || !_state.stalled) return;
    final crept = _crept;
    _update((s) => s.copyWith(stalled: false));
    if (crept) unawaited(seek(_stallStart).catchError((Object _) {}));
  }

  bool get _crept => _stallEnd - _stallStart > const Duration(seconds: 1);

  /// Seeks a stall whose engine clock crept back to its start. The seek
  /// resets the stall's start and end, so it happens once.
  Future<void> _rewindStall() {
    if (!_state.stalled || !_crept) return Future.value();
    return seek(_stallStart).catchError((Object _) {});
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
    _noteAudioStarted();
    _checkOutro();
    _checkSponsor();
  }

  /// The spans of the sponsor chapters of the loaded episode.
  List<SponsorSpan> get _sponsorSpans =>
      sponsorSpans(_state.chapters, _confirmedDuration);

  /// Marks the sponsor spans that [position] lands in (a seek, a resume, a
  /// chapter tap, the intro skip) as not to be skipped in this load. Only
  /// inside a span counts: a seek just before one still crosses its start by
  /// playing.
  void _markLanding(Duration position) {
    for (final span in _sponsorSpans) {
      if (span.contains(position)) _sponsorHandled.add(span.start);
    }
  }

  /// Skips the sponsor chapter the playback is in, when the podcast's setting
  /// is on and the chapter is not handled yet (see [_sponsorHandled]).
  ///
  /// Playing into a chapter is not told apart by the position the previous
  /// event had: while the engine buffers (or is otherwise not playing) the
  /// position moves on without a check, and the next event would then look
  /// like a landing. Every landing (a seek, a chapter tap, a resume, the
  /// intro skip, turning the setting on) is marked as handled where it
  /// happens instead, so a chapter that is not handled and holds the
  /// position was entered by playing.
  void _checkSponsor() {
    final s = _state;
    if (!_podcast.skipsSponsors ||
        s.episode == null ||
        s.chapters.isEmpty ||
        !s.playing ||
        s.loading ||
        !s.audioStarted ||
        s.completed ||
        s.error != null) {
      return;
    }
    for (final span in _sponsorSpans) {
      if (_sponsorHandled.contains(span.start) || !span.contains(s.position)) {
        continue;
      }
      _sponsorHandled.add(span.start);
      unawaited(_skipSponsor(span, s.position, _generation));
      return;
    }
  }

  /// Jumps from [from] to the end of [span]; the episode ends instead when
  /// the span reaches its end or the outro.
  Future<void> _skipSponsor(SponsorSpan span, Duration from, int load) async {
    final duration = _confirmedDuration;
    final outro = _outroPoint;
    final ends =
        duration != null &&
        (span.end >= duration || (outro != null && span.end >= outro));
    final serial = ++_sponsorSerial;
    final skip = SponsorSkip(
      start: span.start,
      end: span.end,
      serial: serial,
      undoable: !ends,
    );
    if (ends) {
      _outroReached = true;
      _set(
        _state.copyWith(
          completed: true,
          playing: false,
          position: duration,
          // A jump, not playback: the statistics count the interval as
          // skipped only.
          seekCount: _state.seekCount + 1,
          skipped: _state.skipped + (duration - from),
          sponsorSkip: skip,
        ),
      );
      unawaited(_engine.pause().catchError((Object _) {}));
      return;
    }
    // The jump is published before the platform seek, as [seek] does: the
    // engine reports the target position while it seeks, and that must not
    // look like playback (the statistics would count the interval as
    // listened as well as skipped).
    final skippedBefore = _state.skipped;
    _update(
      (s) => s.copyWith(
        position: span.end,
        seekCount: s.seekCount + 1,
        skipped: skippedBefore + (span.end - from),
      ),
    );
    try {
      await _engine.seek(span.end);
    } catch (_) {
      _sponsorSerial--;
      if (load == _generation && !_disposed) {
        _update(
          (s) => s.copyWith(
            position: from,
            seekCount: s.seekCount + 1,
            skipped: skippedBefore,
          ),
        );
      }
      return;
    }
    if (load != _generation || _disposed) return;
    _update((s) => s.copyWith(sponsorSkip: skip));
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

  /// The engine reports what it trimmed since its own load; the trimmed time
  /// of the engines this episode ran on before is [_trimBase]. Only grows.
  void _onTrimmed(Duration trimmed) {
    final total = _trimBase + trimmed;
    _audioUpdate((s) => total > s.trimmed ? s.copyWith(trimmed: total) : s);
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
    if (_holdOutro ||
        _outroReached ||
        point == null ||
        s.episode == null ||
        s.completed ||
        (!s.audioStarted && position == null) ||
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
    unawaited(_engine.pause().catchError((Object _) {}));
  }

  void _audioFail(Object error, [StackTrace? stack]) {
    if (!_sourceLoading) return;
    if (_station != null) {
      _liveDropped(error);
      return;
    }
    final position = error is PlayerException
        ? error.networkFailurePosition
        : null;
    if (position != null &&
        !_state.waitingForNetwork &&
        _streamStarted &&
        _wantPlaying &&
        _state.playing &&
        !_state.completed &&
        _state.error == null) {
      _connectionLost(position);
      return;
    }
    // A failed reconnect after a route change (an unplug among them): the
    // episode moves to the standard engine PAUSED, whatever the order of the
    // route notifications was, so it never starts on the speaker.
    final reconnect =
        error is NativeEngineError && error.code == 'engine_reconnect_failed';
    if (_fallBackAfterEngineFailure(paused: reconnect)) return;
    _fail(error, stack);
  }

  /// The effects engine failed while it held a loaded source (a route change
  /// it could not restart, a read error, a failed start): the standard engine
  /// takes the episode over at the current position instead of stopping it.
  /// False when this is not such a failure (the caller reports the error).
  ///
  /// With [paused] the standard engine loads the episode at the kept position
  /// and does not start it.
  bool _fallBackAfterEngineFailure({bool paused = false}) {
    if (!_sourceLoadedOnce ||
        _disposed ||
        identical(_engine, _standard) ||
        _state.episode == null ||
        _state.completed ||
        _state.error != null) {
      return false;
    }
    // The engine's own stop after the failure must not turn the intent to
    // play off, but a pause that came first (the user's, or the engine's
    // own after an unplug) stays: the fallback never starts audio then.
    _update(
      (s) => s.copyWith(
        playing: !paused && _wantPlaying && s.playing,
        clearError: true,
        effectsUnavailable: true,
      ),
    );
    if (paused) _wantPlaying = false;
    unawaited(handOver(_standard));
    return true;
  }

  void _connectionLost(Duration position) {
    _generation++;
    _wantPlaying = false;
    _sourceLoading = false; // Ignore the discarded source's late events.
    _streamStarted = false;
    _startTimer?.cancel();
    _watchStart = false;
    final reconnecting = _state.waitingForNetwork;
    final network = _network;
    _recordError(const AudioConnectionLost());
    _update(
      (s) => s.copyWith(
        error: const AudioConnectionLost(),
        waitingForNetwork: reconnecting
            ? _resumeDeadline != null
            : network != null,
        position: position,
        playing: false,
        loading: false,
      ),
    );
    unawaited(_engine.stop().catchError((Object _) {}));

    if (network == null) return;
    if (!reconnecting) {
      _retryAttempt = 0;
      _resumeDeadline = Timer(const Duration(minutes: 10), _cancelReconnect);
      _reconnect = network.watch().listen((type) {
        // The first result can already be online if the device switched
        // networks before the failed source reported its error.
        if (type == NetworkType.none) return;
        _reconnectNow();
      }, onError: (Object _) {});
    }
    _scheduleRetry();
  }

  /// A stream can die while the device stays online (a socket the Wi-Fi
  /// power save dropped, I1): no network change comes, so the player also
  /// tries again after each wait of [liveDelays], then every last wait,
  /// until the reconnect window ends. Offline, it waits for the network.
  void _scheduleRetry() {
    if (_resumeDeadline == null) return;
    _retry?.cancel();
    final wait = liveDelays[min(_retryAttempt, liveDelays.length - 1)];
    _retry = Timer(wait, () {
      _retry = null;
      // A wait counts only when it starts a reload: the network watch can
      // reload first (it answers at once while online).
      if (!_offline && _reconnectNow()) _retryAttempt++;
    });
  }

  /// Reloads the lost episode; false when there is nothing to reload.
  bool _reconnectNow() {
    if (_disposed || _resumeDeadline == null || _wantPlaying) return false;
    final state = _state;
    unawaited(
      _load(
        state.podcast!,
        state.episode!,
        resumeAt: state.position,
        reconnecting: true,
      ),
    );
    return true;
  }

  void _cancelReconnect() {
    _clearReconnectWatch();
    // A station reconnects on its own backoff (see [_liveDropped]).
    if (_station != null) return;
    if (!_state.waitingForNetwork) return;
    if (_wantPlaying) {
      // Invalidate a reload in flight, not just its network subscription.
      _connectionLost(_lastResumeAt!);
    } else {
      _update((s) => s.copyWith(waitingForNetwork: false));
    }
  }

  void _clearReconnectWatch() {
    _retry?.cancel();
    _retry = null;
    _resumeDeadline?.cancel();
    _resumeDeadline = null;
    final reconnect = _reconnect;
    _reconnect = null;
    if (reconnect != null) unawaited(reconnect.cancel());
  }

  /// A streamed load that makes no audio within [audioStartTimeout] stops
  /// and reports [AudioStartTimeout]: the network daemon can wait forever
  /// without an error (I28). Only the first start counts: the load is
  /// started once data is buffered ahead of the playhead (see
  /// [_noteAudioStarted]);
  /// after that, later buffering and seeks are left alone. A pause cancels
  /// the deadline and a resume of a load that has not started arms a fresh
  /// one. A load that failed already is left alone too. Playing again
  /// ([resume] after the error) loads the episode again.
  void _armStartTimeout(int generation, Duration from) {
    _watchStart = true;
    _buffered = Duration.zero;
    _bufferedBase = null;
    _loadStart = from;
    _update((s) => s.copyWith(audioStarted: false));
    _scheduleStartDeadline(generation);
  }

  void _scheduleStartDeadline(int generation) {
    _startTimer?.cancel();
    if (!_watchStart || !_wantPlaying) return;
    _startTimer = Timer(audioStartTimeout, () {
      if (_disposed || generation != _generation || !_watchStart) return;
      final s = _state;
      if (!_wantPlaying || s.error != null || s.completed) return;
      if (s.waitingForNetwork) {
        _connectionLost(_lastResumeAt!);
        return;
      }
      _generation++; // the load still waiting gives up
      _wantPlaying = false;
      _sourceLoading = false;
      _watchStart = false;
      _streamStarted = false;
      _abandoned = true;
      // Stopping (not pausing) abandons the load the platform may still be
      // waiting on: a pause can be a no-op while the source is loading.
      unawaited(_engine.stop().catchError((Object _) {}));
      _recordError(const AudioStartTimeout());
      _update(
        (s) => s.copyWith(
          error: const AudioStartTimeout(),
          playing: false,
          loading: false,
          // The position that ran on without audio was never listened to.
          position: _loadStart,
        ),
      );
    });
  }

  /// Latches the start of the audio: data buffered more than [_startLead]
  /// ahead of the playhead, and either grown past the first buffered report
  /// of the load or with the playhead moved on past the load's start. Ready,
  /// playing and a moving position alone are no evidence, and neither is a
  /// buffered report at the start position: on iOS all of these happen while
  /// the server never answers (I28). A short episode can arrive in a single
  /// report: then the whole episode buffered, or the playhead moving on with
  /// that data ahead, is the start.
  void _noteAudioStarted({bool buffering = false}) {
    final base = _bufferedBase;
    if (!_watchStart || base == null) return;
    final position = _state.position;
    if (_buffered <= position + _startLead) return;
    final duration = _confirmedDuration;
    final whole = duration != null && _buffered >= duration - _startLead;
    // Growth counts only when the buffered report itself is ahead: a position
    // jumping back below an old buffered value is not data arriving.
    final grew = buffering && _buffered > base + _startLead;
    final moved = position > _loadStart + _startLead;
    if (!whole && !grew && !moved) return;
    _watchStart = false;
    _streamStarted = true;
    _startTimer?.cancel();
    _update((s) => s.copyWith(audioStarted: true));
  }

  void _fail(Object error, [StackTrace? _]) {
    if (error is PlayerInterruptedException) return;
    if (_station != null) {
      if (_sourceLoading) _liveDropped(error);
      return;
    }
    if (_state.waitingForNetwork && _wantPlaying) {
      // Only a lost connection keeps the reconnect going; any other reload
      // error (an unsupported format, a bad status) ends it with the normal
      // error. An episode's pre-engine steps read no network.
      if (error is PlayerException && error.networkFailurePosition != null) {
        _connectionLost(_lastResumeAt!);
        return;
      }
      // The reload that failed must not go on to the engine (a caught
      // speed write lets it pass its generation check otherwise).
      _generation++;
      _wantPlaying = false;
      _sourceLoading = false;
      _clearReconnectWatch();
    }
    _recordError(error);
    _update(
      (s) => s.copyWith(
        error: errorFrom(error),
        playing: false,
        loading: false,
        waitingForNetwork: false,
      ),
    );
  }

  @override
  Future<void> play(
    Podcast podcast,
    Episode episode, {
    bool exactStart = false,
  }) => _load(
    podcast,
    episode,
    exactStart: exactStart,
    resumeAt:
        _state.error is AudioConnectionLost &&
            _state.episode?.guid == episode.guid &&
            _state.podcast?.feedUrl == podcast.feedUrl
        ? _state.position
        : null,
  );

  /// Starts [episode] at [at] (source time): the intro skip does not apply
  /// and the saved position is not read (a normal load that continues where
  /// the caller says).
  Future<void> startAt(Podcast podcast, Episode episode, Duration at) =>
      _load(podcast, episode, resumeAt: at);

  /// The engine playback runs on now.
  PlaybackEngine get engine => _engine;

  /// Makes [next] the engine of the loads to come. The engine left behind is
  /// paused and no longer reports into the state; the loaded source (if any)
  /// is not moved: see [handOver].
  void selectEngine(PlaybackEngine next) {
    if (_disposed || identical(next, _engine)) return;
    unawaited(_engine.pause().catchError((Object _) {}));
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _engine = next;
    if (_volume != (_engineVolumes[next] ?? 1.0)) {
      unawaited(_writeVolume(next));
    }
    _sourceLoading = false;
    _stopIcy();
    _subscribe();
    if (_state.effectsApplied != next.appliesEffects) {
      _update((s) => s.copyWith(effectsApplied: next.appliesEffects));
    }
  }

  /// The effects engine failed outside playback (a live change of effects it
  /// could not apply): the standard engine takes the episode over at the
  /// current position, still playing if it was, and the state says so
  /// ([PlaybackState.effectsUnavailable]).
  Future<void> fallBackToStandardEngine() {
    if (_disposed ||
        identical(_engine, _standard) ||
        _state.episode == null ||
        _station != null ||
        _state.completed) {
      return Future.value();
    }
    _update((s) => s.copyWith(clearError: true, effectsUnavailable: true));
    return handOver(_standard);
  }

  /// Moves the loaded episode to [next] at its current source position,
  /// without the player's state noticing a restart: [PlaybackState.loadId],
  /// `skipped`, `seekCount`, `speed`, the chapters and whether it plays all
  /// carry over, and the intro skip does not apply. Without a playable
  /// episode (nothing loaded, completed, failed) only the engine changes.
  Future<void> handOver(PlaybackEngine next) {
    if (_disposed || identical(next, _engine)) return Future.value();
    final podcast = _state.podcast;
    final episode = _state.episode;
    if (podcast == null ||
        episode == null ||
        _station != null ||
        _state.completed ||
        _state.error != null) {
      selectEngine(next);
      return Future.value();
    }
    selectEngine(next);
    return _reload(podcast, episode);
  }

  /// Loads the current episode again on the same engine, at its current
  /// source position and **paused** (no audio starts until Play): the state
  /// carries over like in [handOver]. It rebuilds the source after the system
  /// reset the media services (iOS), when the old one is gone. Does nothing
  /// for a station, nothing loaded, a completed episode or one with an error
  /// other than a lost connection: Play takes its existing path for those (a
  /// natural completion without an outro latch, error or abandonment goes
  /// through the engine's play, as before). Playback-state updates (completion
  /// included) are suppressed while waiting for [after]; a dispose while
  /// waiting releases the wait.
  @override
  Future<void> reloadPaused([Future<void>? after]) async {
    final podcast = _state.podcast;
    final episode = _state.episode;
    if (_disposed || podcast == null || episode == null || _station != null) {
      return;
    }
    // A lost connection (waiting for the network, or a retry in flight): the
    // reconnect ends here, with no new loss published and no engine stop; it
    // resumes from the position it was lost at, not from a live clock.
    final lost =
        _state.error is AudioConnectionLost || _state.waitingForNetwork;
    if (_state.completed || (_state.error != null && !lost)) return;
    final at = !lost
        ? null
        : (_state.error is AudioConnectionLost
              ? _state.position
              : (_lastResumeAt ?? _state.position));
    // Everything pending ends now, before anything is awaited: the network
    // coming back, a retry or a play waiting for the session must not load
    // or play meanwhile.
    _clearReconnectWatch();
    _wantPlaying = false;
    _startTimer?.cancel();
    final generation = ++_generation;
    // Playback-state updates of the discarded source (its end included) are
    // suppressed while the reload waits.
    _sourceLoading = false;
    unawaited(_engine.pause().catchError((Object _) {}));
    _update(
      (s) => s.copyWith(
        playing: false,
        waitingForNetwork: false,
        clearError: lost,
      ),
    );
    if (after != null) {
      // Settles when [after] does, failure or not (the caller's own failure;
      // the episode is rebuilt all the same, and a late one is observed here),
      // or when the player is disposed.
      final settled = after.then((_) {}, onError: (Object _) {});
      await Future.any([settled, _released.future]);
      if (_disposed || generation != _generation) return;
    }
    await _reload(podcast, episode, at: at, paused: true);
  }

  /// Loads [episode] again at the last trusted position, keeping the state
  /// and the playing intent (a hand-over load).
  Future<void> _reload(
    Podcast podcast,
    Episode episode, {
    Duration? at,
    bool paused = false,
  }) {
    // A load that has not reached its source yet starts again as it was
    // asked (the saved position is read again).
    final pending = !_sourceLoadedOnce;
    return _load(
      podcast,
      episode,
      // The last trusted position: the live one once the audio started,
      // else where the load really started (never a phantom one).
      resumeAt:
          at ??
          (pending
              ? _lastResumeAt
              : (_state.audioStarted ? _state.position : _loadStart)),
      exactStart: at == null && pending && _lastExactStart,
      handOver: true,
      holdOutro: paused,
    );
  }

  /// Loads and starts [episode]. With [resumeAt] it starts there instead of
  /// at the saved position, and never skips the intro (a normal load that
  /// continues where the user is). With [exactStart] the saved position is
  /// the start, even zero: the intro is not skipped either.
  Future<void> _load(
    Podcast podcast,
    Episode episode, {
    Duration? resumeAt,
    bool exactStart = false,
    bool handOver = false,
    bool reconnecting = false,
    bool holdOutro = false,
  }) async {
    // A closed player takes no new request (and so pins nothing).
    if (_disposed) return;
    _leaveLive();
    final generation = ++_generation;
    _holdOutro = holdOutro;
    _startTimer?.cancel();
    _watchStart = false;
    // Only a streamed source that already started keeps its start.
    _streamStarted = handOver && _streamStarted;
    _abandoned = false;
    if (!handOver) {
      _chaptersLoad++;
      _chaptersStarted = false;
      _sponsorHandled.clear();
      _fresh = false;
    }
    _lastResumeAt = resumeAt;
    _lastExactStart = exactStart;
    _sourceLoadedOnce = false;
    _playedSinceLoad = false;
    // A hand-over goes on with the state of the episode it moves.
    final wasPlaying = _state.playing;
    _wantPlaying = handOver ? wasPlaying : true;
    final carried = _state;
    _trimBase = handOver ? carried.trimmed : Duration.zero;
    final pinned = _pin(podcast, episode);
    _sourceLoading = false;
    _outroReached = false;
    _confirmedDuration = null;
    _dropPodcastWatch();
    _podcast = const PodcastPlaybackSettings();
    // The previous episode must not keep playing while the new one is read.
    unawaited(_engine.pause().catchError((Object _) {}));
    _set(
      handOver
          ? carried.copyWith(
              playing: wasPlaying,
              loading: true,
              clearError: true,
              waitingForNetwork: false,
              streaming: false,
            )
          : PlaybackState(
              loadId: generation,
              speed: _appliedSpeed,
              podcast: podcast,
              episode: episode,
              playing: true,
              loading: true,
              duration: episode.duration,
              effectsApplied: _engine.appliesEffects,
              waitingForNetwork: reconnecting,
            ),
    );
    if (!reconnecting) _clearReconnectWatch();
    if (!pinned) {
      // The file is being deleted: no path is read and nothing is loaded (if
      // the delete is rolled back the copy must not play unprotected). The
      // error state is the normal "cannot play"; Resume or a new play pins
      // again and loads.
      _wantPlaying = false;
      _recordError(const LocalFileUnavailable());
      _update(
        (s) => s.copyWith(
          error: const LocalFileUnavailable(),
          playing: false,
          loading: false,
        ),
      );
      return;
    }
    try {
      final start = resumeAt ?? await _startPosition(podcast, episode);
      if (generation != _generation) return;
      if (!handOver) {
        _fresh = start == Duration.zero && resumeAt == null && !exactStart;
      }
      final own = await _watchPodcast(podcast, generation);
      if (generation != _generation) return;
      await _effectsFollower?.follow(podcast.feedUrl);
      if (generation != _generation) return;
      _podcast = own;
      await _reconcileSpeed();
      if (generation != _generation) return;
      if (start > Duration.zero) _update((s) => s.copyWith(position: start));
      final initial = start > Duration.zero ? start : null;
      final local = await _localPath(podcast, episode);
      if (generation != _generation) return;
      if (!_chaptersStarted) {
        _chaptersStarted = true;
        unawaited(_loadChapters(_chaptersLoad, podcast, episode));
      }
      _sourceLoading = true;
      var loaded = false;
      Duration? loadedDuration;
      Future<bool> tryFile(String path) async {
        try {
          loadedDuration = await _engine.loadFile(path, start: initial);
          return true;
        } catch (_) {
          // The file cannot be opened. What the failed attempt reported (its
          // duration) is discarded: only the next source's own confirmation
          // counts from here.
          if (generation != _generation) return false;
          _confirmedDuration = null;
          _update((s) => s.copyWith(clearError: true));
          return false;
        }
      }

      if (local == null && !identical(_engine, _standard)) {
        // The engine was chosen while the file was there; it is gone now
        // (the choice and this lookup are two reads). An engine that plays
        // local files only never streams: the standard one takes over.
        _fallBackToStandard();
        await _reconcileSpeed();
        if (generation != _generation) return;
        _sourceLoading = true;
      }
      if (local != null) {
        loaded = await tryFile(local);
        if (generation != _generation) return;
        if (!loaded && !identical(_engine, _standard)) {
          // Never stream on another engine: the standard one takes over at
          // the same position, keeping the playing intent.
          _fallBackToStandard();
          _sourceLoading = true;
          _update((s) => s.copyWith(loading: true, playing: _wantPlaying));
          await _reconcileSpeed();
          if (generation != _generation) return;
          loaded = await tryFile(local);
          if (generation != _generation) return;
        }
      }
      if (loaded) {
        // A local file needs no start wait, whatever the source before it.
        _streamStarted = false;
        _update((s) => s.copyWith(audioStarted: true));
      } else {
        // Streaming: a source that has not started waits for its audio,
        // also after a hand-over; one that did start goes on.
        _update((s) => s.copyWith(streaming: true));
        if (!_streamStarted) _armStartTimeout(generation, start);
        loadedDuration = await _engine.loadUrl(
          episode.enclosure.url.toString(),
          start: initial,
        );
        if (generation != _generation) return;
      }
      // Settle where the load is about to start: the source's own duration,
      // then the outro, before any audio starts. An episode that is already
      // completed (the outro, or the audio's own end) is never started.
      _sourceLoadedOnce = true;
      _confirm(loadedDuration);
      // A paused reload only rebuilds the source: the outro is decided when
      // the episode plays on, not by the reload.
      if (!holdOutro) _checkOutro(position: start, ignoreLoading: true);
      if (_outroReached || _state.completed) return;
      // Only an episode that starts from zero skips its intro: resuming a
      // saved position never does.
      if (start == Duration.zero && resumeAt == null && !exactStart) {
        await _skipIntro(generation, loadedDuration);
        if (generation != _generation) return;
      }
      if (_outroReached || _state.completed) return;
      if (_wantPlaying) _startPlayback();
    } catch (e, st) {
      if (generation != _generation) return;
      _fail(e, st);
    }
  }

  /// The loaded episode leaves the effects engine for the standard one: the
  /// state says so ([PlaybackState.effectsUnavailable]) and clears the error
  /// the failed attempt may have left.
  void _fallBackToStandard() {
    selectEngine(_standard);
    _update((s) => s.copyWith(clearError: true, effectsUnavailable: true));
  }

  // ---- Live radio (D52) ----

  @override
  Future<void> playStation(RadioStation station) => _startLive(station);

  /// Loads [station] and starts it from its live edge, replacing whatever is
  /// loaded. With [reconnecting] it is an automatic reload of the same
  /// station after a drop: the load id and the attempt count carry on and the
  /// state keeps saying it waits for the network until audio plays.
  Future<void> _startLive(
    RadioStation station, {
    bool reconnecting = false,
  }) async {
    if (_disposed) return;
    final generation = ++_generation;
    _cancelLiveTimers();
    _startTimer?.cancel();
    _stallTimer?.cancel();
    _clearReconnectWatch();
    _watchStart = false;
    _streamStarted = false;
    _abandoned = false;
    // Nothing of an episode carries over: no chapters, sponsors, outro or
    // podcast settings.
    _chaptersLoad++;
    _chaptersStarted = true;
    _sponsorHandled.clear();
    _fresh = false;
    _lastResumeAt = null;
    _lastExactStart = false;
    _sourceLoadedOnce = false;
    _playedSinceLoad = false;
    _sourceLoading = false;
    _outroReached = false;
    _confirmedDuration = null;
    _wantPlaying = true;
    _station = station;
    if (!reconnecting) {
      _liveAttempt = 0;
      _releasePin();
    }
    _dropPodcastWatch();
    _podcast = const PodcastPlaybackSettings();
    unawaited(_engine.pause().catchError((Object _) {}));
    final (podcast, episode) = liveItemOf(station);
    _set(
      PlaybackState(
        loadId: reconnecting ? _state.loadId : generation,
        // The same load goes on: a reconnect is not a new Play.
        resumeCount: reconnecting ? _state.resumeCount : 0,
        podcast: podcast,
        episode: episode,
        station: station,
        playing: true,
        loading: true,
        streaming: true,
        effectsApplied: _engine.appliesEffects,
        waitingForNetwork: reconnecting,
      ),
    );
    _armLiveDeadline(generation);
    try {
      await _reconcileSpeed();
      if (generation != _generation) return;
      final url = await _streamResolver.resolve(
        station.streamUrl,
        hls: station.hls,
      );
      if (generation != _generation) return;
      final engine = _engine;
      if (engine is! LiveStreamEngine) {
        _wantPlaying = false;
        _cancelLiveTimers();
        _update(
          (s) => s.copyWith(
            error: 'This engine cannot play a live stream',
            playing: false,
            loading: false,
            waitingForNetwork: false,
          ),
        );
        return;
      }
      _sourceLoading = true;
      _stopIcy();
      // A title only counts when this load's stream sends it: whatever the
      // engine replays on subscription is dropped, so a title is never
      // carried over from the previous station, nor from before a reconnect
      // (the title stays cleared until the stream sends a new one).
      final listen = ++_icyListen;
      _icyReplaying = true;
      _icySub = engine.icyTitles.listen(_onIcyTitle, onError: (Object _) {});
      scheduleMicrotask(() {
        if (listen == _icyListen) _icyReplaying = false;
      });
      await engine.loadLive(url, hls: station.hls);
      if (generation != _generation) return;
      _sourceLoadedOnce = true;
      if (_wantPlaying) _startPlayback();
    } catch (e) {
      if (generation != _generation) return;
      _liveDropped(e);
    }
  }

  /// The engine's status for a live stream: it plays, buffers, or has ended
  /// (a live stream that ends has dropped).
  void _onLiveStatus(EngineStatus s) {
    if (!_sourceLoading || !_wantPlaying) return;
    if (s.completed) {
      _liveDropped(const AudioConnectionLost());
      return;
    }
    _update((state) => state.copyWith(playing: s.playing, loading: s.loading));
    if (s.playing && !s.loading) {
      _liveDeadline?.cancel();
      _liveDeadline = null;
      _liveStable ??= Timer(liveStableAfter, () {
        _liveStable = null;
        _liveAttempt = 0;
      });
    } else {
      // Only continuous steady playback earns the attempts back.
      _liveStable?.cancel();
      _liveStable = null;
      if (s.loading && _liveDeadline == null) {
        // Rebuffering: it has [audioStartTimeout] to come back.
        _armLiveDeadline(_generation);
      }
    }
  }

  void _armLiveDeadline(int generation) {
    _liveDeadline?.cancel();
    _liveDeadline = Timer(audioStartTimeout, () {
      _liveDeadline = null;
      _liveDropped(const AudioStartTimeout(), generation);
    });
  }

  void _onIcyTitle(String? title) {
    if (_station == null || !_sourceLoading || _icyReplaying) return;
    // The text comes from the stream: no control characters, bounded length.
    var text = title
        ?.replaceAll(RegExp(r'[\u0000-\u001F\u007F-\u009F]'), '')
        .trim();
    if (text != null && text.runes.length > liveTitleMaxLength) {
      text = String.fromCharCodes(text.runes.take(liveTitleMaxLength)).trim();
    }
    _update(
      (s) => text == null || text.isEmpty
          ? s.copyWith(clearLiveTitle: true)
          : s.copyWith(liveTitle: text),
    );
  }

  /// The live stream ended, failed or made no audio: reconnect after the next
  /// wait of [liveDelays], or show the error once they are used up. Nothing
  /// is done once the user does not want playback ([_wantPlaying]) or for an
  /// event of an older load ([generation]).
  void _liveDropped(Object error, [int? generation]) {
    final station = _station;
    if (station == null || _disposed || !_wantPlaying || _liveBackoff != null) {
      return;
    }
    if (generation != null && generation != _generation) return;
    final load = ++_generation; // the dropped load gives up
    _sourceLoading = false; // ...and its late events are ignored
    _sourceLoadedOnce = false;
    _cancelLiveTimers();
    unawaited(_engine.stop().catchError((Object _) {}));
    final attempt = _liveAttempt++;
    if (attempt >= liveDelays.length) {
      _wantPlaying = false;
      final connection =
          error is AudioStartTimeout ||
          error is AudioConnectionLost ||
          (error is PlayerException && error.networkFailurePosition != null);
      _recordError(
        connection && error is PlayerException
            ? const AudioConnectionLost()
            : error,
      );
      _update(
        (s) => s.copyWith(
          error: connection
              ? (error is PlayerException ? const AudioConnectionLost() : error)
              : errorFrom(error),
          playing: false,
          loading: false,
          waitingForNetwork: false,
        ),
      );
      return;
    }
    _update(
      (s) => s.copyWith(
        clearError: true,
        playing: true,
        loading: true,
        waitingForNetwork: true,
      ),
    );
    _liveBackoff = Timer(liveDelays[attempt], () {
      _liveBackoff = null;
      if (_disposed || !_wantPlaying || load != _generation) return;
      unawaited(_startLive(station, reconnecting: true));
    });
  }

  /// A pause on a live stream leaves it (it is not buffered to resume from):
  /// the next play reconnects at the live edge.
  Future<void> _pauseLive() {
    _wantPlaying = false;
    _generation++; // a load or a reconnect in flight gives up
    _sourceLoading = false;
    _cancelLiveTimers();
    _update(
      (s) =>
          s.copyWith(playing: false, loading: false, waitingForNetwork: false),
    );
    return _guard(_engine.stop);
  }

  void _cancelLiveTimers() {
    _liveDeadline?.cancel();
    _liveDeadline = null;
    _liveBackoff?.cancel();
    _liveBackoff = null;
    _liveStable?.cancel();
    _liveStable = null;
  }

  void _stopIcy() {
    final sub = _icySub;
    _icySub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  /// An episode (or nothing) takes over from a station: its timers, title
  /// listener and speed rule go.
  void _leaveLive() {
    _station = null;
    _cancelLiveTimers();
    _stopIcy();
  }

  /// Lets go of the episode held for the downloads: a station replaces it.
  void _releasePin() {
    final held = _pinned;
    _pinned = null;
    if (held != null) _localFiles?.unpin(held.$1, held.$2);
  }

  /// Looks up the chapters of [episode] and adds them to the state, unless
  /// another episode was loaded meanwhile. Nothing here fails playback.
  Future<void> _loadChapters(int load, Podcast podcast, Episode episode) async {
    final finder = _chapters;
    if (finder == null) return;
    try {
      final found = await finder.load(podcast.feedUrl, episode);
      if (load != _chaptersLoad || found.isEmpty) return;
      _update((s) => s.copyWith(chapters: found));
      if (_fresh) {
        _checkSponsor();
      } else {
        // Where playback already is (a resume, a seek) is not an entry.
        _markLanding(_state.position);
      }
    } catch (_) {
      // Chapters are optional.
    }
  }

  /// A live stream plays at normal speed only; the setting waits for the next
  /// episode.
  double get _effectiveSpeed =>
      _station != null ? defaultSpeed : _podcast.speed ?? _globalSpeed;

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
    // Turned on inside a sponsor chapter: that is not an entry.
    if (settings.skipsSponsors && !_podcast.skipsSponsors) {
      _markLanding(_state.position);
    }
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
      await _engine.seek(intro);
    } catch (_) {
      return;
    }
    if (generation != _generation) return;
    // The intro skip is a seek: landing inside a sponsor chapter is a landing
    // there, not an entry (also for chapters that arrive later).
    _fresh = false;
    _markLanding(intro);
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
  ///
  /// False when the pin of a file of My files was refused (the automatic
  /// deletion is taking it): the caller must not read its path.
  bool _pin(Podcast podcast, Episode episode) {
    final files = _localFiles;
    if (files == null) return true;
    final key = (normalizeFeedUrl(podcast.feedUrl), episode.guid);
    final old = _pinned;
    if (old == key) return true;
    // A refused pin (a file of My files that is being deleted) holds nothing:
    // the load goes on, finds no file and fails like any missing one, and
    // there is nothing to release.
    final granted = files.pin(key.$1, key.$2);
    _pinned = granted ? key : null;
    if (old != null) files.unpin(old.$1, old.$2);
    return granted;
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
  void _startPlayback() {
    final generation = _generation;
    unawaited(
      _engine.play().catchError((Object error, StackTrace stack) {
        if (generation != _generation) return;
        if (error is PlayerException && error.networkFailurePosition != null) {
          _audioFail(error, stack);
        } else if (isEngineFailure(error) && _fallBackAfterEngineFailure()) {
          // The effects engine could not start: playing on the standard one.
        } else {
          _fail(error, stack);
        }
      }),
    );
  }

  /// Runs a player command, turning a failure into [PlaybackState.error].
  Future<void> _guard(Future<void> Function() command) async {
    try {
      await command();
    } catch (e, st) {
      _fail(e, st);
    }
  }

  @override
  Future<void> pause() {
    if (_station != null) return _pauseLive();
    _cancelReconnect();
    _wantPlaying = false;
    _startTimer?.cancel();
    // A stall that crept without audio is left at its start, not where the
    // engine's clock went.
    final rewind = _rewindStall();
    if (_state.loading) _update((s) => s.copyWith(playing: false));
    return Future.wait([rewind, _guard(_engine.pause)]).then((_) {});
  }

  @override
  Future<void> unload() async {
    if (_disposed || _state.episode == null) return;
    _cancelReconnect();
    _leaveLive();
    final generation = ++_generation; // loads and reconnects in flight give up
    _wantPlaying = false;
    _startTimer?.cancel();
    _stallTimer?.cancel();
    _clearReconnectWatch();
    _watchStart = false;
    _streamStarted = false;
    _sourceLoading = false; // the released source's late events are ignored
    _sourceLoadedOnce = false;
    _abandoned = false;
    _outroReached = false;
    _chaptersLoad++;
    _sponsorHandled.clear();
    _dropPodcastWatch();
    _podcast = const PodcastPlaybackSettings();
    _releasePin();
    _set(PlaybackState(loadId: generation, speed: _appliedSpeed));
    await _guard(_engine.stop);
  }

  @override
  Future<void> resume() {
    // The listener pressed play, whatever the player was doing.
    _update((s) => s.copyWith(resumeCount: s.resumeCount + 1));
    final station = _station;
    if (station != null) {
      // Already playing (or reconnecting): nothing to do. Otherwise back to
      // the live edge, never to where it was paused.
      if (_wantPlaying && _state.error == null) return Future.value();
      return _startLive(station);
    }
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
        // A sponsor chapter that ended the episode leaves no outro point:
        // the end is the duration.
        final end = _outroPoint ?? _confirmedDuration;
        final position = _state.position;
        return _load(
          podcast,
          episode,
          resumeAt: end == null || position < end ? position : Duration.zero,
        );
      }
      if (_state.error != null || _abandoned) return play(podcast, episode);
    }
    _wantPlaying = true;
    _holdOutro = false;
    _scheduleStartDeadline(_generation);
    _startPlayback();
    return Future.value();
  }

  @override
  Future<void> seek(Duration position) {
    // A live stream has nothing to seek in.
    if (_station != null) return Future.value();
    return _seek(position);
  }

  Future<void> _seek(Duration position) => _guard(() async {
    // The jump is published before the platform seek: just_audio reports the
    // target position before the seek completes, and that must not look like
    // playback to observers (the listening history counts playback).
    final before = _state.position;
    _holdOutro = false;
    _fresh = false;
    _markLanding(position);
    _update((s) => s.copyWith(position: position, seekCount: s.seekCount + 1));
    _stallStart = _stallEnd = position;
    try {
      await _engine.seek(position);
    } catch (_) {
      // The platform never got there: put the position back, as another jump
      // so it is not taken for playback either.
      _update((s) => s.copyWith(position: before, seekCount: s.seekCount + 1));
      rethrow;
    }
    // Before the audio starts, the user's jump is the trusted position: a
    // hand-over or a timeout goes back here, not to where the load began.
    if (!_state.audioStarted) _loadStart = position;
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

  @override
  Future<void> setVolume(double volume) {
    _volume = volume.isNaN ? 1.0 : volume.clamp(0.0, 1.0);
    return _writeVolume(_engine);
  }

  /// Tells [engine] the volume asked for. A failing write is not a playback
  /// error (the volume is a convenience of the sleep timer): it is dropped,
  /// and the engine is written again the next time it is chosen.
  Future<void> _writeVolume(PlaybackEngine engine) async {
    final wanted = _volume;
    _engineVolumes[engine] = wanted;
    // One retry: a transient failure of the write that restores 100 % would
    // leave the audio quiet.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await engine.setVolume(wanted);
        return;
      } catch (_) {
        if (wanted != _volume) return; // a newer write owns the engine now
      }
    }
    // Unknown on that engine: written again when it is chosen.
    _engineVolumes[engine] = -1;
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
        final engine = _engine;
        if (wanted == (_engineSpeeds[engine] ?? defaultSpeed)) {
          _appliedSpeed = wanted;
          _update((s) => s.speed == wanted ? s : s.copyWith(speed: wanted));
          return;
        }
        try {
          await engine.setSpeed(wanted);
        } catch (e, st) {
          _fail(e, st);
          return;
        }
        _engineSpeeds[engine] = wanted;
        _appliedSpeed = wanted;
      }
    });
    _speedWrites = run;
    return run;
  }

  @override
  Future<void> dispose() async {
    if (!_released.isCompleted) _released.complete();
    _cancelReconnect();
    _leaveLive();
    _disposed = true;
    _generation++; // loads in flight give up
    _startTimer?.cancel();
    _stallTimer?.cancel();
    await _networkSub?.cancel();
    _streamResolver.dispose();
    _dropPodcastWatch();
    final held = _pinned;
    _pinned = null;
    if (held != null) _localFiles?.unpin(held.$1, held.$2);
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _engine.dispose();
    await _changes.close();
  }
}
