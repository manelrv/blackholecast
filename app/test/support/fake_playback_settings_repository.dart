import 'dart:async';

import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/playback_settings.dart';

/// In-memory [PlaybackSettingsRepository] for widget and player tests.
///
/// Mirrors the validation of the real one: values are normalized or rejected
/// the same way. The call lists record every write.
class FakePlaybackSettingsRepository implements PlaybackSettingsRepository {
  FakePlaybackSettingsRepository([this._settings = const PlaybackSettings()]);

  PlaybackSettings _settings;
  final _changes = StreamController<PlaybackSettings>.broadcast();
  final speedCalls = <double>[];
  final skipBackCalls = <int>[];
  final skipForwardCalls = <int>[];
  final autoplayCalls = <bool>[];
  final continueWithPodcastCalls = <bool>[];
  final headsetButtonsCalls = <HeadsetButtonsMode>[];
  final allowMobileDataCalls = <bool>[];
  final notifyCalls = <bool>[];
  final deleteAfterListeningCalls = <bool>[];
  final defaultEpisodeSortCalls = <EpisodeSort>[];
  final sleepFadeCalls = <int>[];

  PlaybackSettings get current => _settings;

  /// Number of [watch] streams currently listened to.
  int get activeWatchers => _activeWatchers;
  var _activeWatchers = 0;

  /// Error to emit on every [watch] stream after its first value, simulating
  /// a database that was closed underneath the listener.
  Object? watchError;

  @override
  Stream<PlaybackSettings> watch() {
    late final StreamController<PlaybackSettings> controller;
    StreamSubscription<PlaybackSettings>? sub;
    controller = StreamController<PlaybackSettings>(
      onListen: () {
        _activeWatchers++;
        controller.add(_settings);
        final error = watchError;
        if (error != null) controller.addError(error);
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () {
        _activeWatchers--;
        return sub?.cancel();
      },
    );
    return controller.stream;
  }

  void _set(PlaybackSettings next) {
    if (next == _settings) return;
    _settings = next;
    _changes.add(next);
  }

  @override
  Future<void> setSpeed(double speed) async {
    speedCalls.add(speed);
    _set(_settings.copyWith(speed: normalizeSpeed(speed)));
  }

  @override
  Future<void> setSkipBack(int seconds) async {
    skipBackCalls.add(seconds);
    if (!skipBackOptions.contains(seconds)) throw ArgumentError.value(seconds);
    _set(_settings.copyWith(skipBack: seconds));
  }

  @override
  Future<void> setSkipForward(int seconds) async {
    skipForwardCalls.add(seconds);
    if (!skipForwardOptions.contains(seconds)) {
      throw ArgumentError.value(seconds);
    }
    _set(_settings.copyWith(skipForward: seconds));
  }

  @override
  Future<void> setContinueWithPodcast(bool value) async {
    continueWithPodcastCalls.add(value);
    _set(_settings.copyWith(continueWithPodcast: value));
  }

  @override
  Future<void> setAutoplayQueue(bool autoplay) async {
    autoplayCalls.add(autoplay);
    _set(_settings.copyWith(autoplayQueue: autoplay));
  }

  @override
  Future<void> setHeadsetButtons(HeadsetButtonsMode mode) async {
    headsetButtonsCalls.add(mode);
    _set(_settings.copyWith(headsetButtons: mode));
  }

  @override
  Future<void> setAllowMobileData(bool allow) async {
    allowMobileDataCalls.add(allow);
    _set(_settings.copyWith(allowMobileData: allow));
  }

  @override
  Future<void> setNotifyNewEpisodes(bool notify) async {
    notifyCalls.add(notify);
    _set(_settings.copyWith(notifyNewEpisodes: notify));
  }

  @override
  Future<void> setDeleteAfterListening(bool delete) async {
    deleteAfterListeningCalls.add(delete);
    _set(_settings.copyWith(deleteAfterListening: delete));
  }

  @override
  Future<void> setDefaultEpisodeSort(EpisodeSort sort) async {
    defaultEpisodeSortCalls.add(sort);
    _set(_settings.copyWith(defaultEpisodeSort: sort));
  }

  @override
  Future<void> setSleepFadeSeconds(int seconds) async {
    sleepFadeCalls.add(seconds);
    if (!sleepFadeOptions.contains(seconds)) throw ArgumentError.value(seconds);
    _set(_settings.copyWith(sleepFadeSeconds: seconds));
  }
}
