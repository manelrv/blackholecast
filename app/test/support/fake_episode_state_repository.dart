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
  final savePositionCalls = <(Uri, String, Duration)>[];
  final markPlayedCalls = <(Uri, String)>[];
  final _changes = StreamController<void>.broadcast();
  final _played = StreamController<EpisodeRef>.broadcast();

  @override
  Stream<EpisodeRef> get playedEvents => _played.stream;

  /// Sets the state of an episode without recording a call.
  void seed(Uri feedUrl, String guid, EpisodeState state) {
    _states[(normalizeFeedUrl(feedUrl), guid)] = state;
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
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async =>
      _states[(normalizeFeedUrl(feedUrl), guid)] ?? const EpisodeState();

  @override
  Future<void> savePosition(Uri feedUrl, String guid, Duration position) async {
    savePositionCalls.add((feedUrl, guid, position));
    final key = (normalizeFeedUrl(feedUrl), guid);
    final old = _states[key] ?? const EpisodeState();
    _states[key] = EpisodeState(
      position: position.isNegative ? Duration.zero : position,
      played: old.played,
      playedAt: old.playedAt,
    );
    _changes.add(null);
  }

  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async {
    markPlayedCalls.add((feedUrl, guid));
    final wasPlayed = _states[(normalizeFeedUrl(feedUrl), guid)]?.played;
    _states[(normalizeFeedUrl(feedUrl), guid)] = EpisodeState(
      played: true,
      playedAt: DateTime.now().toUtc(),
    );
    _changes.add(null);
    if (wasPlayed != true) _played.add(EpisodeRef(feedUrl, guid));
  }
}
