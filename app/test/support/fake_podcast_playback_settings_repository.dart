import 'dart:async';

import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [PodcastPlaybackSettingsRepository] for player and widget
/// tests; validates like the real one and records every write.
class FakePodcastPlaybackSettingsRepository
    implements PodcastPlaybackSettingsRepository {
  final _values = <Uri, PodcastPlaybackSettings>{};
  final _changes = StreamController<Uri>.broadcast();
  final speedCalls = <(Uri, double?)>[];
  final skipIntroCalls = <(Uri, int)>[];
  final skipOutroCalls = <(Uri, int)>[];

  /// Number of [watch] streams currently listened to.
  int get activeWatchers => _watchers;
  var _watchers = 0;

  PodcastPlaybackSettings of(Uri feedUrl) =>
      _values[normalizeFeedUrl(feedUrl)] ?? const PodcastPlaybackSettings();

  /// Stores [settings] as if another device (or an earlier write) had.
  void seed(Uri feedUrl, PodcastPlaybackSettings settings) {
    final key = normalizeFeedUrl(feedUrl);
    _values[key] = settings;
    _changes.add(key);
  }

  @override
  Stream<PodcastPlaybackSettings> watch(Uri feedUrl) {
    final key = normalizeFeedUrl(feedUrl);
    late final StreamController<PodcastPlaybackSettings> controller;
    StreamSubscription<Uri>? sub;
    controller = StreamController<PodcastPlaybackSettings>(
      onListen: () {
        _watchers++;
        controller.add(of(key));
        sub = _changes.stream
            .where((k) => k == key)
            .listen((_) => controller.add(of(key)));
      },
      onCancel: () {
        _watchers--;
        return sub?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<void> setSpeed(Uri feedUrl, double? speed) async {
    speedCalls.add((feedUrl, speed));
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: speed == null ? null : normalizeSpeed(speed),
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: old.skipOutroSeconds,
      ),
    );
  }

  @override
  Future<void> setSkipIntro(Uri feedUrl, int seconds) async {
    skipIntroCalls.add((feedUrl, seconds));
    if (!isSkipSeconds(seconds)) throw ArgumentError.value(seconds);
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: seconds,
        skipOutroSeconds: old.skipOutroSeconds,
      ),
    );
  }

  @override
  Future<void> setSkipOutro(Uri feedUrl, int seconds) async {
    skipOutroCalls.add((feedUrl, seconds));
    if (!isSkipSeconds(seconds)) throw ArgumentError.value(seconds);
    final old = of(feedUrl);
    seed(
      feedUrl,
      PodcastPlaybackSettings(
        speed: old.speed,
        skipIntroSeconds: old.skipIntroSeconds,
        skipOutroSeconds: seconds,
      ),
    );
  }
}
