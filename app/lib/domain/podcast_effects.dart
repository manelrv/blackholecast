/// The audio effects of the podcast that plays: its own trim level and voice
/// boost, else the global ones (listen-better, S2/S3).
///
/// Pure Dart. The engines read [PodcastEffects] as their
/// [PlaybackEffectsSource]; the playback code tells it which podcast plays
/// with [PodcastEffects.follow], so a change of the podcast's override applies
/// live to its playing episode.
library;

import 'dart:async';

import 'playback_effects.dart';
import 'podcast_playback_settings.dart';

/// What the playback code needs to tell which podcast plays.
abstract interface class PodcastEffectsFollower {
  /// Makes the podcast with [feedUrl] (null: none) the one the effects are
  /// for. Completes once its settings are read, so [PlaybackEffectsSource]
  /// `current` is right for it; calling it again for the same podcast does
  /// nothing.
  Future<void> follow(Uri? feedUrl);
}

/// The effects in force for the followed podcast: each of its trim level and
/// voice boost that is set, else the [global] value. Without a followed
/// podcast, the global effects.
class PodcastEffects implements PlaybackEffectsSource, PodcastEffectsFollower {
  PodcastEffects({required this._global, required this._settings}) {
    _last = current;
    _globalSub = _global.changes.listen((_) => _emitIfChanged());
  }

  final PlaybackEffectsSource _global;
  final PodcastPlaybackSettingsRepository _settings;
  final _changes = StreamController<PlaybackEffects>.broadcast();
  late final StreamSubscription<PlaybackEffects> _globalSub;
  StreamSubscription<PodcastPlaybackSettings>? _sub;
  PodcastPlaybackSettings _own = const PodcastPlaybackSettings();
  Uri? _feed;
  Future<void>? _ready;

  /// The wait of the follow whose first value has not come yet: completed when
  /// a newer follow (or dispose) replaces it, so nobody waits for a podcast
  /// that is no longer followed.
  Completer<void>? _pending;
  late PlaybackEffects _last;
  var _disposed = false;

  @override
  PlaybackEffects get current => _own.effectiveEffects(_global.current);

  @override
  Stream<PlaybackEffects> get changes => _changes.stream;

  void _emitIfChanged() {
    final now = current;
    if (now == _last || _disposed) return;
    _last = now;
    _changes.add(now);
  }

  @override
  Future<void> follow(Uri? feedUrl) {
    if (_disposed) return Future.value();
    if (feedUrl == _feed && _ready != null) return _ready!;
    final old = _sub;
    _sub = null;
    if (old != null) unawaited(old.cancel());
    _releasePending();
    _feed = feedUrl;
    _own = const PodcastPlaybackSettings();
    if (feedUrl == null) {
      _ready = Future.value();
      _emitIfChanged();
      return _ready!;
    }
    final first = Completer<void>();
    _pending = first;
    void value(PodcastPlaybackSettings own) {
      if (_disposed || feedUrl != _feed) return;
      _own = own;
      if (!first.isCompleted) first.complete();
      if (identical(_pending, first)) _pending = null;
      _emitIfChanged();
    }

    try {
      _sub = _settings
          .watch(feedUrl)
          .listen(
            value,
            // Unreadable settings: the global effects.
            onError: (Object _) => value(const PodcastPlaybackSettings()),
          );
    } catch (_) {
      value(const PodcastPlaybackSettings());
    }
    return _ready = first.future;
  }

  void _releasePending() {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _releasePending();
    await _globalSub.cancel();
    await _sub?.cancel();
    _sub = null;
    await _changes.close();
  }
}
