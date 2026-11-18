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

  /// Sets the state of an episode without recording a call.
  void seed(Uri feedUrl, String guid, EpisodeState state) =>
      _states[(normalizeFeedUrl(feedUrl), guid)] = state;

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
  }

  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async {
    markPlayedCalls.add((feedUrl, guid));
    _states[(normalizeFeedUrl(feedUrl), guid)] = EpisodeState(
      played: true,
      playedAt: DateTime.now().toUtc(),
    );
  }
}
