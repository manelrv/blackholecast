import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// [EpisodeChapters] double: no network, no files. [load] answers what was
/// set with [set] (nothing by default); every call is recorded.
class FakeEpisodeChapters implements EpisodeChapters {
  final _chapters = <(Uri, String), List<Chapter>>{};
  final loadCalls = <(Uri, String)>[];
  final saveCalls = <(Uri, Episode)>[];

  /// Waited for by [load] after recording the call.
  Future<void>? loadGate;

  /// Thrown by [saveForDownload] when set (after recording the call).
  Object? saveError;

  /// Thrown by [load] when set (after recording the call).
  Object? loadError;

  void set(Uri feedUrl, String guid, List<Chapter> chapters) =>
      _chapters[(normalizeFeedUrl(feedUrl), guid)] = chapters;

  @override
  Future<List<Chapter>> load(Uri feedUrl, Episode episode) async {
    loadCalls.add((normalizeFeedUrl(feedUrl), episode.guid));
    await loadGate;
    final error = loadError;
    if (error != null) throw error;
    return _chapters[(normalizeFeedUrl(feedUrl), episode.guid)] ?? const [];
  }

  @override
  Future<void> saveForDownload(Uri feedUrl, Episode episode) async {
    saveCalls.add((normalizeFeedUrl(feedUrl), episode));
    final error = saveError;
    if (error != null) throw error;
  }
}
