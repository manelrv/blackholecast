import 'dart:async';

import 'package:audio_session/audio_session.dart';

import '../../domain/episode_player.dart';

/// Pauses and resumes an [EpisodePlayer] as the system audio session asks.
///
/// This class is the only owner of interruptions: the player must be built
/// with `handleInterruptions: false`.
///
/// - An interruption that begins (a call, another app's audio) pauses
///   playback and remembers which load it paused. When a transient one ends,
///   playback resumes only if that same load is still current and paused: any
///   explicit play, a new load or an error forgets it. An interruption of
///   unknown type never resumes.
/// - Duck interruptions are ignored: the player has no volume control.
/// - Headphones unplugged ([becomingNoisy]) pauses and cancels any pending
///   resume.
/// - Media services reset (iOS only; [mediaServicesWereReset]): the system
///   destroyed its audio objects. What is pending (a reconnect, a play) ends
///   at once; [reconfigure] sets the session up again (configuration and
///   activation; its failure is ignored); then an episode is reloaded at its
///   position **paused** ([reloadPaused]; no audio starts without Play) and a
///   station is paused (Play reconnects it). Nothing loaded: only the session.
///
/// The streams are those of `AudioSession`; tests pass their own.
class AudioSessionController {
  AudioSessionController(
    this._player, {
    required Stream<AudioInterruptionEvent> interruptions,
    required Stream<void> becomingNoisy,
    Stream<void>? mediaServicesWereReset,
    this._reconfigure,
    this._reloadPaused,
  }) {
    _subs = [
      ?mediaServicesWereReset?.listen((_) => unawaited(_onReset())),
      interruptions.listen(_onInterruption),
      becomingNoisy.listen((_) => _onNoisy()),
      _player.states.listen(_onState),
    ];
  }

  final EpisodePlayer _player;
  final Future<void> Function()? _reconfigure;
  final Future<void> Function(Future<void> after)? _reloadPaused;
  late final List<StreamSubscription<Object?>> _subs;

  /// The load that an interruption paused and that should resume after it.
  int? _resumeLoad;

  /// An explicit play, another load or a failure cancels the pending resume.
  void _onState(PlaybackState s) {
    if (_resumeLoad != null &&
        (s.playing || s.loadId != _resumeLoad || s.error != null)) {
      _resumeLoad = null;
    }
  }

  void _onInterruption(AudioInterruptionEvent event) {
    if (event.type == AudioInterruptionType.duck) return;
    if (event.begin) {
      if (_player.state.playing) {
        _resumeLoad = _player.state.loadId;
        unawaited(_player.pause());
      }
      return;
    }
    final s = _player.state;
    final resume =
        _resumeLoad == s.loadId &&
        event.type == AudioInterruptionType.pause &&
        s.episode != null &&
        !s.playing &&
        s.error == null;
    _resumeLoad = null;
    if (resume) unawaited(_player.resume());
  }

  Future<void> _onReset() async {
    _resumeLoad = null;
    // What is pending (a reconnect, a play) ends now; the session is set up
    // again; then what was loaded is rebuilt paused. Whatever happens to the
    // session, what was playing ends paused: a play goes through the normal
    // activation later.
    final reconfigured = Completer<void>();
    Future<void> rebuilt = Future.value();
    try {
      final s = _player.state;
      if (s.station != null) {
        rebuilt = _player.pause();
      } else if (s.episode != null) {
        rebuilt = _reloadPaused?.call(reconfigured.future) ?? rebuilt;
      }
    } catch (_) {
      // The player reports its own errors in its state.
    }
    final guarded = rebuilt.then((_) {}, onError: (Object _) {});
    try {
      await _reconfigure?.call();
    } catch (_) {
      // The next play activates the session again.
    }
    reconfigured.complete();
    await guarded;
  }

  void _onNoisy() {
    _resumeLoad = null;
    if (_player.state.playing) unawaited(_player.pause());
  }

  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
  }
}
