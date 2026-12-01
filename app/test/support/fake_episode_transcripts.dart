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

  /// The language and model [saveGenerated] was given, per episode GUID.
  final generatedMeta = <String, (String?, String?)>{};
  var saveGeneratedResult = true;

  @override
  Future<bool> saveGenerated(
    Uri feedUrl,
    Episode episode,
    List<TranscriptSegment> segments, {
    String? language,
    String? model,
  }) async {
    generatedSaves++;
    if (!saveGeneratedResult) return false;
    generated[episode.guid] = segments;
    generatedMeta[episode.guid] = (language, model);
    return true;
  }

  @override
  Future<Transcript?> generatedTranscript(Uri feedUrl, Episode episode) async {
    final segments = generated[episode.guid];
    return segments == null
        ? null
        : Transcript(segments: segments, synced: true);
  }

  /// The episodes [deleteGenerated] was called for, and how many times
  /// [deleteAllGenerated] and [syncGenerated] ran.
  final deletedGenerated = <(Uri, String)>[];
  var deleteAllCalls = 0;
  var syncCalls = 0;

  @override
  Future<void> deleteGenerated(Uri feedUrl, Episode episode) async {
    deletedGenerated.add((normalizeFeedUrl(feedUrl), episode.guid));
    generated.remove(episode.guid);
  }

  @override
  Future<void> deleteAllGenerated() async {
    deleteAllCalls++;
    generated.clear();
  }

  @override
  Future<GeneratedTranscriptsUsage> generatedUsage() async =>
      GeneratedTranscriptsUsage(
        count: generated.length,
        bytes: generated.values.fold<int>(
          0,
          (sum, segments) => sum + segments.length * 1000,
        ),
      );

  @override
  Future<void> syncGenerated() async => syncCalls++;

  @override
  Future<TranscriptRef?> savedTranscript(Uri feedUrl, Episode episode) async =>
      saved[episode.guid];
}
