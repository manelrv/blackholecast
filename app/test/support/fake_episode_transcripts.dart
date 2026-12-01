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

  /// What [saveGenerated] was given, per episode GUID; [generatedSaves] counts
  /// the calls, [saveGeneratedResult] is what it answers.
  final generated = <String, List<TranscriptSegment>>{};
  var generatedSaves = 0;
  var saveGeneratedResult = true;

  @override
  Future<bool> saveGenerated(
    Uri feedUrl,
    Episode episode,
    List<TranscriptSegment> segments,
  ) async {
    generatedSaves++;
    if (!saveGeneratedResult) return false;
    generated[episode.guid] = segments;
    return true;
  }

  @override
  Future<Transcript?> generatedTranscript(Uri feedUrl, Episode episode) async {
    final segments = generated[episode.guid];
    return segments == null
        ? null
        : Transcript(segments: segments, synced: true);
  }

  @override
  Future<TranscriptRef?> savedTranscript(Uri feedUrl, Episode episode) async =>
      saved[episode.guid];
}
