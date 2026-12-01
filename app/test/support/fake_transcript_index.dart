import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/domain/transcript_index.dart';

/// [TranscriptIndex] double: the lines and the entry per episode, in memory.
class FakeTranscriptIndex implements TranscriptIndex {
  /// The lines of each episode, by (normalized feed URL, guid).
  final lines = <(Uri, String), List<TranscriptLine>>{};

  /// What is known of each episode, by (normalized feed URL, guid).
  final entries = <(Uri, String), TranscriptIndexEntry>{};

  /// How many times [replace] ran, and how many times [markOpened] did.
  var replaces = 0;
  var marks = 0;

  /// Makes every call throw.
  var failing = false;

  List<String>? texts(Uri feedUrl, String guid) {
    final found = lines[(normalizeFeedUrl(feedUrl), guid)];
    return found == null ? null : [for (final l in found) l.text];
  }

  TranscriptIndexEntry? entryOf(Uri feedUrl, String guid) =>
      entries[(normalizeFeedUrl(feedUrl), guid)];

  /// Forgets everything (what an unsubscribe does).
  void clear() {
    lines.clear();
    entries.clear();
  }

  @override
  Future<void> replace(
    Uri feedUrl,
    String guid,
    Transcript transcript, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  }) async {
    if (failing) throw StateError('index down');
    replaces++;
    final key = (normalizeFeedUrl(feedUrl), guid);
    final found = transcriptLines(transcript);
    if (found.isEmpty) {
      lines.remove(key);
    } else {
      lines[key] = found;
    }
    entries[key] = TranscriptIndexEntry(source, found.length, stamp);
  }

  @override
  Future<void> removeGenerated(Uri feedUrl, String guid) async {
    if (failing) throw StateError('index down');
    final key = (normalizeFeedUrl(feedUrl), guid);
    if (entries[key]?.source != TranscriptSource.generated) return;
    lines.remove(key);
    entries.remove(key);
  }

  @override
  Future<TranscriptIndexEntry?> entry(Uri feedUrl, String guid) async {
    if (failing) throw StateError('index down');
    return entries[(normalizeFeedUrl(feedUrl), guid)];
  }

  @override
  Future<void> markOpened(Uri feedUrl, String guid) async {
    if (failing) throw StateError('index down');
    marks++;
    final key = (normalizeFeedUrl(feedUrl), guid);
    final e = entries[key];
    if (e != null && e.source == TranscriptSource.download) {
      entries[key] = TranscriptIndexEntry(
        TranscriptSource.opened,
        e.lineCount,
        e.stamp,
      );
    }
  }
}
