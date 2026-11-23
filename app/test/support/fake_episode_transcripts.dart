import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcript.dart';

/// [EpisodeTranscripts] double: no network, no files. [load] answers what was
/// set with [set] (null, an error, by default); every call is recorded.
class FakeEpisodeTranscripts implements EpisodeTranscripts {
  final _byUrl = <Uri, Transcript?>{};
  final loadCalls = <(Uri, String, TranscriptRef)>[];
  final saveCalls = <(Uri, Episode)>[];

  /// Waited for by [load] after recording the call.
  Future<void>? loadGate;

  /// Waited for by [saveForDownload] after recording the call.
  Future<void>? saveGate;

  /// The file [savedTranscript] answers, per episode GUID.
  final saved = <String, TranscriptRef>{};

  /// Thrown by [saveForDownload] when set (after recording the call).
  Object? saveError;

  /// What [load] answers for the transcript file at [url].
  void set(Uri url, Transcript? transcript) => _byUrl[url] = transcript;

  @override
  Future<Transcript?> load(
    Uri feedUrl,
    Episode episode,
    TranscriptRef ref,
  ) async {
    loadCalls.add((normalizeFeedUrl(feedUrl), episode.guid, ref));
    await loadGate;
    return _byUrl[ref.url];
  }

  @override
  Future<void> saveForDownload(Uri feedUrl, Episode episode) async {
    saveCalls.add((normalizeFeedUrl(feedUrl), episode));
    await saveGate;
    final error = saveError;
    if (error != null) throw error;
  }

  @override
  Future<TranscriptRef?> savedTranscript(Uri feedUrl, Episode episode) async =>
      saved[episode.guid];
}
