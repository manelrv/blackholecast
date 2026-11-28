import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';

/// [TranscriptIndex] double: the lines per episode, in memory.
class FakeTranscriptIndex implements TranscriptIndex {
  /// The lines of each episode, by (normalized feed URL, guid).
  final lines = <(Uri, String), List<TranscriptLine>>{};

  /// How many times [replace] ran.
  var replaces = 0;

  /// Makes [replace] and [has] throw.
  var failing = false;

  List<String>? texts(Uri feedUrl, String guid) {
    final found = lines[(normalizeFeedUrl(feedUrl), guid)];
    return found == null ? null : [for (final l in found) l.text];
  }

  @override
  Future<void> replace(Uri feedUrl, String guid, Transcript transcript) async {
    if (failing) throw StateError('index down');
    replaces++;
    lines[(normalizeFeedUrl(feedUrl), guid)] = transcriptLines(transcript);
  }

  @override
  Future<bool> has(Uri feedUrl, String guid) async {
    if (failing) throw StateError('index down');
    return lines.containsKey((normalizeFeedUrl(feedUrl), guid));
  }
}
