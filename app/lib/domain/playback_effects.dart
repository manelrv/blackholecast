/// Audio effects applied while playing: silence trimming and voice boost
/// (listen-better, S2/S3).
///
/// Pure Dart. The user's choice is stored on the device by
/// `SettingsPlaybackEffects`; it is not synced yet (T3d adds sync, per-podcast
/// overrides, the player indicator and the statistics).
library;

import 'dart:async';

/// How much silence is shortened.
enum TrimLevel { off, light, medium, strong }

/// The effects that apply to playback.
class PlaybackEffects {
  const PlaybackEffects({this.trim = TrimLevel.off, this.boost = false});

  /// No effects.
  static const none = PlaybackEffects();

  final TrimLevel trim;

  /// Voice boost / volume levelling.
  final bool boost;

  /// Whether anything needs audio processing.
  bool get active => trim != TrimLevel.off || boost;

  PlaybackEffects copyWith({TrimLevel? trim, bool? boost}) =>
      PlaybackEffects(trim: trim ?? this.trim, boost: boost ?? this.boost);

  @override
  bool operator ==(Object other) =>
      other is PlaybackEffects && other.trim == trim && other.boost == boost;

  @override
  int get hashCode => Object.hash(trim, boost);

  @override
  String toString() => 'PlaybackEffects(trim: ${trim.name}, boost: $boost)';
}

/// Where the effects in force come from.
abstract interface class PlaybackEffectsSource {
  /// The effects now.
  PlaybackEffects get current;

  /// Every change after [current] (only distinct values).
  Stream<PlaybackEffects> get changes;
}

/// A [PlaybackEffectsSource] the user can change.
abstract interface class PlaybackEffectsStore implements PlaybackEffectsSource {
  Future<void> setTrim(TrimLevel level);

  Future<void> setBoost(bool enabled);
}

/// [PlaybackEffectsStore] held in memory; [set] changes it.
class InMemoryPlaybackEffects implements PlaybackEffectsStore {
  InMemoryPlaybackEffects([this._current = PlaybackEffects.none]);

  PlaybackEffects _current;
  final _changes = StreamController<PlaybackEffects>.broadcast();

  @override
  PlaybackEffects get current => _current;

  @override
  Stream<PlaybackEffects> get changes => _changes.stream;

  void set(PlaybackEffects effects) {
    if (effects == _current) return;
    _current = effects;
    _changes.add(effects);
  }

  @override
  Future<void> setTrim(TrimLevel level) async =>
      set(_current.copyWith(trim: level));

  @override
  Future<void> setBoost(bool enabled) async =>
      set(_current.copyWith(boost: enabled));
}
