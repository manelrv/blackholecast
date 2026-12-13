import 'dart:async';

import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [EpisodeStateRepository] for widget and player tests.
///
/// Set [initial] to preload states; the call lists record every write.
class FakeEpisodeStateRepository implements EpisodeStateRepository {
  FakeEpisodeStateRepository([Map<(Uri, String), EpisodeState>? initial]) {
    initial?.forEach(
      (key, state) => _states[(normalizeFeedUrl(key.$1), key.$2)] = state,
    );
  }

  final _states = <(Uri, String), EpisodeState>{};

  /// When set, [savePosition] and [markUnplayed] throw it.
  Object? error;
  final savePositionCalls = <(Uri, String, Duration)>[];
  final markPlayedCalls = <(Uri, String)>[];
  final markUnplayedCalls = <(Uri, String)>[];
  final restoreCalls = <(Uri, String, EpisodeState)>[];
  final archiveCalls = <(Uri, String)>[];
  final unarchiveCalls = <(Uri, String)>[];
  // Order of the last change of each state, for [watchStarted].
  final _changedAt = <(Uri, String), int>{};
  var _tick = 0;
  final _changes = StreamController<void>.broadcast();
  final _played = StreamController<EpisodeRef>.broadcast();

  @override
  Stream<EpisodeRef> get playedEvents => _played.stream;

  /// Sets the state of an episode without recording a call.
  void seed(Uri feedUrl, String guid, EpisodeState state) {
    _states[(normalizeFeedUrl(feedUrl), guid)] = state;
    _changedAt[(normalizeFeedUrl(feedUrl), guid)] = _tick++;
    _changes.add(null);
  }

  Map<String, EpisodeState> _forFeed(Uri feedUrl) {
    final key = normalizeFeedUrl(feedUrl);
    return {
      for (final e in _states.entries)
        if (e.key.$1 == key) e.key.$2: e.value,
    };
  }

  @override
  Stream<Map<String, EpisodeState>> watchPodcast(Uri feedUrl) {
    late final StreamController<Map<String, EpisodeState>> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<Map<String, EpisodeState>>(
      onListen: () {
        controller.add(_forFeed(feedUrl));
        sub = _changes.stream.listen((_) => controller.add(_forFeed(feedUrl)));
      },
      // Not returned: a future from the root zone would never complete under
      // the test clock, so `watch(...).first` would hang.
      onCancel: () => unawaited(sub?.cancel()),
    );
    return controller.stream;
  }

  @override
  Stream<Map<EpisodeRef, EpisodeState>> watchAll() {
    late final StreamController<Map<EpisodeRef, EpisodeState>> controller;
    StreamSubscription<void>? sub;
    Map<EpisodeRef, EpisodeState> all() => {
      for (final e in _states.entries) EpisodeRef(e.key.$1, e.key.$2): e.value,
    };
    controller = StreamController<Map<EpisodeRef, EpisodeState>>(
      onListen: () {
        controller.add(all());
        sub = _changes.stream.listen((_) => controller.add(all()));
      },
      // Not returned: a future from the root zone would never complete under
      // the test clock, so `watch(...).first` would hang.
      onCancel: () => unawaited(sub?.cancel()),
    );
    return controller.stream;
  }

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async =>
      _states[(normalizeFeedUrl(feedUrl), guid)] ?? const EpisodeState();

  @override
  Future<void> savePosition(Uri feedUrl, String guid, Duration position) async {
    if (error != null) throw error!;
    savePositionCalls.add((feedUrl, guid, position));
    final key = (normalizeFeedUrl(feedUrl), guid);
    final old = _states[key] ?? const EpisodeState();
    _states[key] = EpisodeState(
      position: position.isNegative ? Duration.zero : position,
      played: old.played,
      playedAt: old.playedAt,
      archived: old.archived,
    );
    _changedAt[key] = _tick++;
    _changes.add(null);
  }

  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async {
    markPlayedCalls.add((feedUrl, guid));
    final key = (normalizeFeedUrl(feedUrl), guid);
    final wasPlayed = _states[key]?.played;
    _states[key] = EpisodeState(
      played: true,
      playedAt: DateTime.now().toUtc(),
      archived: _states[key]?.archived ?? false,
    );
    _changedAt[key] = _tick++;
    _changes.add(null);
    if (wasPlayed != true) _played.add(EpisodeRef(feedUrl, guid));
  }

  @override
  Future<void> markUnplayed(Uri feedUrl, String guid) async {
    if (error != null) throw error!;
    markUnplayedCalls.add((feedUrl, guid));
    final key = (normalizeFeedUrl(feedUrl), guid);
    _states[key] = EpisodeState(archived: _states[key]?.archived ?? false);
    _changedAt[key] = _tick++;
    _changes.add(null);
  }

  @override
  Future<void> markPlayedMany(
    Uri feedUrl,
    Iterable<String> guids, {
    bool onlyUntouched = false,
  }) async {
    for (final guid in guids) {
      final state = await get(feedUrl, guid);
      if (onlyUntouched
          ? (state.played ||
                state.position > Duration.zero ||
                state.playedAt != null)
          : state.played) {
        continue;
      }
      await markPlayed(feedUrl, guid);
    }
  }

  @override
  Future<void> markUnplayedMany(Uri feedUrl, Iterable<String> guids) async {
    for (final guid in guids) {
      await markUnplayed(feedUrl, guid);
    }
  }

  @override
  Future<void> restoreState(
    Uri feedUrl,
    String guid,
    EpisodeState previous, {
    bool onlyIfAbsent = false,
  }) async {
    if (error != null) throw error!;
    final key = (normalizeFeedUrl(feedUrl), guid);
    if (onlyIfAbsent && _states.containsKey(key)) return;
    restoreCalls.add((feedUrl, guid, previous));
    _states[key] = EpisodeState(
      position: previous.position,
      played: previous.played,
      playedAt: previous.playedAt,
      archived: _states[key]?.archived ?? false,
    );
    _changedAt[key] = _tick++;
    _changes.add(null);
  }

  void _setArchived(Uri feedUrl, String guid, bool archived) {
    final key = (normalizeFeedUrl(feedUrl), guid);
    final old = _states[key] ?? const EpisodeState();
    if (old.archived == archived) return;
    _states[key] = EpisodeState(
      position: old.position,
      played: old.played,
      playedAt: old.playedAt,
      archived: archived,
    );
    _changedAt[key] = _tick++;
    _changes.add(null);
  }

  @override
  Future<void> archive(Uri feedUrl, String guid) async {
    archiveCalls.add((feedUrl, guid));
    _setArchived(feedUrl, guid, true);
  }

  @override
  Future<void> unarchive(Uri feedUrl, String guid) async {
    unarchiveCalls.add((feedUrl, guid));
    _setArchived(feedUrl, guid, false);
  }

  List<StartedEpisode> _started() {
    final entries =
        [
          for (final e in _states.entries)
            if (e.value.position > Duration.zero &&
                !e.value.played &&
                !e.value.archived)
              e,
        ]..sort(
          (a, b) => (_changedAt[b.key] ?? 0).compareTo(_changedAt[a.key] ?? 0),
        );
    return [
      for (final e in entries)
        StartedEpisode(EpisodeRef(e.key.$1, e.key.$2), e.value.position),
    ];
  }

  @override
  Stream<List<StartedEpisode>> watchStarted() {
    late final StreamController<List<StartedEpisode>> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<List<StartedEpisode>>(
      onListen: () {
        controller.add(_started());
        sub = _changes.stream.listen((_) => controller.add(_started()));
      },
      // Not returned: a future from the root zone would never complete under
      // the test clock, so `watch(...).first` would hang.
      onCancel: () => unawaited(sub?.cancel()),
    );
    return controller.stream;
  }
}
