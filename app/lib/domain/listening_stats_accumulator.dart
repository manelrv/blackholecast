/// Counts what is listened to for the statistics (S3).
library;

import 'dart:async';

import 'clip_player.dart';
import 'episode_player.dart';
import 'listening_stats.dart';
import 'podcast_repository.dart' show normalizeFeedUrl;

/// How long counted time may wait in memory before it is written.
const statsFlushInterval = Duration(seconds: 30);

/// Watches an [EpisodePlayer] and adds the time listened, the time saved by
/// speed and the time skipped to the [ListeningStatsRepository], per local
/// day and podcast.
///
/// "Actual playback" is the rule of the history recorder: the media time that
/// passes while the player is playing and neither loading nor rebuffering, in
/// steps between two states of the same load that start while playing (so the
/// update that reports a pause still adds the stretch before it). A seek
/// (`PlaybackState.seekCount`) and an error never count.
///
/// For a step of `advance` media time at speed `v`: `listened` grows by
/// `advance / v` (wall-clock time) and, when `v > 1`, `speedSaved` by
/// `advance - advance / v`; slower speeds save nothing. `skipSaved` grows by
/// the increase of `PlaybackState.skipped` (the intro and outro skip of the
/// podcast, D16) within a load, playing or not. The step is counted on the
/// local day of the clock when the state arrives.
///
/// Positions are source time, so a step first loses the increase of
/// `PlaybackState.trimmed` (silence the engine removed): `advance` above is the
/// position advance minus it. The removed time accumulates in [trimSaved].
/// The trimmed time and the advance that includes it may arrive in either
/// order (engines report it first, see `PlaybackEngine.trimmed`): what no
/// advance absorbed waits for one. A trim that arrives after its advance was
/// counted is corrected when the next advance absorbs it, and, when playback
/// stops or the episode changes first, by taking it off the time still
/// waiting to be written. A seek forgets what waits (the cut it belongs to
/// is behind the jump). The cases left are a trim that arrives after the
/// write that followed the stop, or after the load changed: the overcount is
/// then at most that trim (one removed silence), and it only happens to an
/// engine that breaks the order above.
///
/// Counted time is kept in memory (microseconds, so rounding never loses
/// time: whole milliseconds are written and the rest waits) and written at
/// most [flushInterval] after it was first counted, and at once when playback
/// stops, pauses or completes, when another episode loads, on [flush] (the app
/// lifecycle flush) and on [dispose]. A write that fails keeps its time in
/// memory for the next flush; nothing is lost while the app runs, and
/// playback is never affected.
class ListeningStatsAccumulator {
  ListeningStatsAccumulator(
    this._player,
    this._repo, {
    ClipActivity? clips,
    DateTime Function()? now,
    this.flushInterval = statsFlushInterval,
  }) : _now = now ?? DateTime.now,
       _clips = clips {
    _previous = _player.state;
    _sub = _player.states.listen(_onState);
    _clipSub = clips?.changes.listen((clip) {
      if (clip == null) _previous = _player.state;
    });
  }

  /// While a clip plays (a preview) nothing is counted; when it ends the
  /// player is followed again from where it is.
  final ClipActivity? _clips;
  StreamSubscription<Object?>? _clipSub;

  final EpisodePlayer _player;
  final ListeningStatsRepository _repo;
  final DateTime Function() _now;
  final Duration flushInterval;
  late final StreamSubscription<PlaybackState> _sub;
  late PlaybackState _previous;
  var _disposed = false;

  /// Microseconds counted and not written yet, by day and normalized feed.
  final _pending = <(String, String), _Counts>{};

  /// When the oldest pending time started; null when nothing waits.
  DateTime? _dirtySince;

  /// Writes what waits [flushInterval] after time was first counted, even if
  /// playback stalls and no state arrives; null when nothing waits.
  Timer? _timer;

  /// Keeps writes in order; never completes with an error.
  Future<void> _writes = Future.value();

  /// A station (live) is never a load that counts toward the statistics.
  static bool _sameLoad(PlaybackState a, PlaybackState b) =>
      !a.live &&
      !b.live &&
      a.episode != null &&
      b.episode != null &&
      a.loadId == b.loadId &&
      a.episode!.guid == b.episode!.guid &&
      a.podcast?.feedUrl != null &&
      b.podcast?.feedUrl != null &&
      normalizeFeedUrl(a.podcast!.feedUrl) ==
          normalizeFeedUrl(b.podcast!.feedUrl);

  void _onState(PlaybackState s) {
    if (_disposed || _clips?.active != null) return;
    final previous = _previous;
    _previous = s;
    if (!_sameLoad(previous, s)) {
      _settleLateTrim(previous.speed);
      _lastCounted = null;
      _heldSkip = Duration.zero;
      // Another episode: what the previous one counted goes out now.
      flush();
      return;
    }
    final at = _now();
    final counts = _Counts();
    var wall = Duration.zero;
    final playedThrough =
        previous.playing &&
        !previous.loading &&
        !s.loading &&
        previous.audioStarted &&
        s.audioStarted &&
        s.error == null &&
        s.seekCount == previous.seekCount;
    // Position is source time: what trimming removed is not playback.
    final trimmed = s.trimmed - previous.trimmed;
    if (trimmed > Duration.zero) {
      _trimSaved += trimmed.inMicroseconds;
      counts.trimSaved = trimmed.inMicroseconds;
    }
    var advance = s.position - previous.position;
    // Trimmed time and the position advance that includes it may arrive in
    // different updates: what no advance absorbed yet waits for one.
    if (s.seekCount != previous.seekCount) _carriedTrim = 0;
    if (trimmed > Duration.zero) _carriedTrim += trimmed.inMicroseconds;
    if (advance > Duration.zero && _carriedTrim > 0) {
      final absorbed = _carriedTrim < advance.inMicroseconds
          ? _carriedTrim
          : advance.inMicroseconds;
      advance -= Duration(microseconds: absorbed);
      _carriedTrim -= absorbed;
    }
    if (playedThrough && advance > Duration.zero) {
      final speed = previous.speed > 0 ? previous.speed : 1.0;
      wall = Duration(microseconds: (advance.inMicroseconds / speed).round());
      counts.listened = wall.inMicroseconds;
      if (speed > 1 && advance > wall) {
        counts.speedSaved = (advance - wall).inMicroseconds;
      }
    }
    var skipped = s.skipped - previous.skipped;
    if (skipped < Duration.zero) skipped = Duration.zero;
    if (!s.audioStarted && !s.completed) {
      // Before the audio started (I29) the intro skip waits for it.
      _heldSkip += skipped;
      skipped = Duration.zero;
    } else {
      skipped += _heldSkip;
      _heldSkip = Duration.zero;
    }
    if (skipped > Duration.zero) counts.skipSaved = skipped.inMicroseconds;
    if (!s.playing || s.completed) _settleLateTrim(previous.speed);
    if (counts.isEmpty) {
      if (!s.playing && _pending.isNotEmpty) flush();
      return;
    }
    final key = (statsDay(at), normalizeFeedUrl(s.podcast!.feedUrl).toString());
    _pending.update(key, (c) => c..add(counts), ifAbsent: () => counts);
    _lastCounted = key;
    _dirtySince ??= at.subtract(wall);
    _timer ??= Timer(flushInterval, () => unawaited(flush()));
    if (!s.playing ||
        s.completed ||
        at.difference(_dirtySince!) >= flushInterval) {
      flush();
    }
  }

  /// Source time silence trimming removed since this accumulator started,
  /// summed over loads (also written, per day and podcast, as `trim_saved`).
  Duration get trimSaved => Duration(microseconds: _trimSaved);
  var _trimSaved = 0;

  /// Skipped time of a load whose audio has not started: counted from then.
  var _heldSkip = Duration.zero;

  /// Trimmed microseconds of this load that no position advance took yet.
  var _carriedTrim = 0;

  /// The day and feed of the latest counted step of this load.
  (String, String)? _lastCounted;

  /// Playback stops (or a seek comes) with trimmed time that no advance
  /// absorbed: it arrived after the advance it belongs to was counted, so
  /// that advance is taken back from the time still waiting to be written
  /// (never below zero), at the speed that advance had.
  void _settleLateTrim(double previousSpeed) {
    final late = _carriedTrim;
    _carriedTrim = 0;
    final key = _lastCounted;
    final pending = key == null ? null : _pending[key];
    if (late <= 0 || pending == null) return;
    final speed = previousSpeed > 0 ? previousSpeed : 1.0;
    final played = (late / speed).round();
    final listened = played < pending.listened ? played : pending.listened;
    pending.listened -= listened;
    if (speed > 1) {
      final saved = late - played;
      pending.speedSaved -= saved < pending.speedSaved
          ? saved
          : pending.speedSaved;
    }
  }

  /// Writes what is counted so far; completes when the writes queued so far
  /// are done. Never throws: a failed write keeps its time for the next one.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    _writes = _writes.then((_) => _write());
    return _writes;
  }

  Future<void> _write() async {
    final batch = <(String, String), _Counts>{};
    for (final entry in _pending.entries.toList()) {
      final whole = entry.value.takeWholeMilliseconds();
      if (!whole.isEmpty) batch[entry.key] = whole;
      if (entry.value.isEmpty) _pending.remove(entry.key);
    }
    // What remains (under a millisecond) waits for the next counted time.
    _dirtySince = null;
    if (batch.isEmpty) return;
    try {
      await _repo.add([
        for (final MapEntry(key: (day, feed), value: c) in batch.entries)
          StatsIncrement(
            day: day,
            feedUrl: Uri.parse(feed),
            listened: Duration(milliseconds: c.listened ~/ 1000),
            speedSaved: Duration(milliseconds: c.speedSaved ~/ 1000),
            skipSaved: Duration(milliseconds: c.skipSaved ~/ 1000),
            trimSaved: Duration(milliseconds: c.trimSaved ~/ 1000),
          ),
      ]);
    } catch (_) {
      for (final MapEntry(:key, :value) in batch.entries) {
        _pending.update(key, (c) => c..add(value), ifAbsent: () => value);
      }
      _dirtySince = _now();
      // Try again later even when playback has stopped.
      if (!_disposed) _timer ??= Timer(flushInterval, () => unawaited(flush()));
    }
  }

  /// Writes what is pending and stops watching the player.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    await _sub.cancel();
    await _clipSub?.cancel();
    await flush();
  }
}

/// Microseconds of the four counters.
class _Counts {
  int listened = 0;
  int speedSaved = 0;
  int skipSaved = 0;
  int trimSaved = 0;

  bool get isEmpty =>
      listened == 0 && speedSaved == 0 && skipSaved == 0 && trimSaved == 0;

  void add(_Counts other) {
    listened += other.listened;
    speedSaved += other.speedSaved;
    skipSaved += other.skipSaved;
    trimSaved += other.trimSaved;
  }

  /// Removes the whole milliseconds from this and returns them (in
  /// microseconds, so a multiple of 1000); the sub-millisecond rest stays.
  _Counts takeWholeMilliseconds() {
    final whole = _Counts()
      ..listened = listened - listened % 1000
      ..speedSaved = speedSaved - speedSaved % 1000
      ..skipSaved = skipSaved - skipSaved % 1000
      ..trimSaved = trimSaved - trimSaved % 1000;
    listened -= whole.listened;
    speedSaved -= whole.speedSaved;
    skipSaved -= whole.skipSaved;
    trimSaved -= whole.trimSaved;
    return whole;
  }
}
