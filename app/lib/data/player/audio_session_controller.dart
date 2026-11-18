import 'dart:async';

import 'package:audio_session/audio_session.dart';

import '../../domain/episode_player.dart';

/// Pauses and resumes an [EpisodePlayer] as the system audio session asks.
///
/// - An interruption that begins (a call, another app's audio) pauses
///   playback. When a transient one ends, playback resumes only if it was
///   playing before. An interruption of unknown type never resumes.
/// - Duck interruptions are ignored: the player has no volume control.
/// - Headphones unplugged ([becomingNoisy]) pauses and cancels any pending
///   resume.
///
/// The streams are those of `AudioSession`; tests pass their own.
class AudioSessionController {
  AudioSessionController(
    this._player, {
    required Stream<AudioInterruptionEvent> interruptions,
    required Stream<void> becomingNoisy,
  }) {
    _subs = [
      interruptions.listen(_onInterruption),
      becomingNoisy.listen((_) => _onNoisy()),
    ];
  }

  final EpisodePlayer _player;
  late final List<StreamSubscription<Object?>> _subs;

  /// True while an interruption paused playback that should resume after it.
  var _resumeAfter = false;

  void _onInterruption(AudioInterruptionEvent event) {
    if (event.type == AudioInterruptionType.duck) return;
    if (event.begin) {
      if (_player.state.playing) {
        _resumeAfter = true;
        unawaited(_player.pause());
      }
      return;
    }
    final resume =
        _resumeAfter &&
        event.type == AudioInterruptionType.pause &&
        !_player.state.playing;
    _resumeAfter = false;
    if (resume) unawaited(_player.resume());
  }

  void _onNoisy() {
    _resumeAfter = false;
    if (_player.state.playing) unawaited(_player.pause());
  }

  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
  }
}
