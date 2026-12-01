/// Transcripts of an episode (S14): the model, the rules that choose among
/// the ones a feed lists, and the interface that finds them.
///
/// Pure Dart: no Flutter, I/O or storage concerns.
library;

import 'podcast.dart';

/// The largest transcript file that is fetched, saved or read (5 MiB).
const transcriptMaxBytes = 5 * 1024 * 1024;

/// The URL a transcript generated on this device is saved under: it is no
/// file of the feed (the `.invalid` host never resolves), so it never matches
/// one of the feed's transcripts and the feed's always wins (D34).
final generatedTranscriptUrl = Uri.parse(
  'https://generated.blackholecast.invalid/transcript.vtt',
);

/// A transcript file format the app can read, in order of preference (the
/// first is preferred): WebVTT, Podcasting 2.0 JSON, SubRip, HTML and plain
/// text. The first three are timed; HTML and text are shown as static text.
enum TranscriptFormat {
  vtt(timed: true),
  json(timed: true),
  srt(timed: true),
  html(timed: false),
  text(timed: false);

  const TranscriptFormat({required this.timed});

  /// Whether segments carry a start time (synced view).
  final bool timed;
}

/// The format of the file [ref] points to: from its MIME type (case and
/// parameters ignored) and, when that says nothing, from the file extension of
/// the URL. Null when the file is not a format the app reads.
TranscriptFormat? transcriptFormatOf(TranscriptRef ref) {
  final mime = ref.mimeType.split(';').first.trim().toLowerCase();
  switch (mime) {
    case 'text/vtt':
      return TranscriptFormat.vtt;
    case 'application/json':
    case 'application/json+transcript':
      return TranscriptFormat.json;
    case 'application/x-subrip':
    case 'application/srt':
    case 'text/srt':
      return TranscriptFormat.srt;
    case 'text/html':
    case 'application/xhtml+xml':
      return TranscriptFormat.html;
    case 'text/plain':
      return TranscriptFormat.text;
  }
  final path = ref.url.path.toLowerCase();
  if (path.endsWith('.vtt')) return TranscriptFormat.vtt;
  if (path.endsWith('.json')) return TranscriptFormat.json;
  if (path.endsWith('.srt')) return TranscriptFormat.srt;
  if (path.endsWith('.html') || path.endsWith('.htm')) {
    return TranscriptFormat.html;
  }
  if (path.endsWith('.txt')) return TranscriptFormat.text;
  return null;
}

/// The readable transcripts of [refs], best first (the first is the one shown
/// by default, and the one saved with a download).
///
/// Language first: a declared language equal to [deviceLanguage] (a BCP 47
/// tag; `_` also accepted; case ignored), then one with the same primary
/// subtag (`es-MX` for `es-ES`), then one that declares none, then any other.
/// Within the same language, by [TranscriptFormat] preference, then a file
/// that is not `rel="captions"` before one that is (see [isCaptionsRef]).
/// Equal ones keep the feed's order. Files in a format the app cannot read are
/// left out.
///
/// [preferredLanguage] (the language the user chose for this podcast) replaces
/// [deviceLanguage] in the rule above when at least one file declares that
/// language or its primary subtag; otherwise it is ignored.
List<TranscriptRef> rankTranscripts(
  List<TranscriptRef> refs, {
  required String deviceLanguage,
  String? preferredLanguage,
}) {
  var device = _tag(deviceLanguage);
  final preferred = _tag(preferredLanguage);
  if (preferred.isNotEmpty &&
      refs.any(
        (r) =>
            transcriptFormatOf(r) != null &&
            _tag(r.language).isNotEmpty &&
            _languageTier(r.language, preferred) <= 1,
      )) {
    device = preferred;
  }
  final entries = <(TranscriptRef, int, int, int, int)>[];
  for (var i = 0; i < refs.length; i++) {
    final format = transcriptFormatOf(refs[i]);
    if (format == null) continue;
    entries.add((
      refs[i],
      _languageTier(refs[i].language, device),
      format.index,
      isCaptionsRef(refs[i]) ? 1 : 0,
      i,
    ));
  }
  entries.sort((a, b) {
    for (var k = 1; k <= 3; k++) {
      final c = _field(a, k).compareTo(_field(b, k));
      if (c != 0) return c;
    }
    return a.$5.compareTo(b.$5);
  });
  return [for (final e in entries) e.$1];
}

int _field((TranscriptRef, int, int, int, int) e, int k) => switch (k) {
  1 => e.$2,
  2 => e.$3,
  _ => e.$4,
};

/// Whether the feed marks [ref] `rel="captions"` (Podcasting 2.0: a captions
/// file, which is still a time-coded transcript; case and spaces ignored).
/// Any other `rel` is unknown and ignored.
bool isCaptionsRef(TranscriptRef ref) =>
    (ref.rel ?? '').trim().toLowerCase() == 'captions';

String _tag(String? value) =>
    (value ?? '').trim().toLowerCase().replaceAll('_', '-');

int _languageTier(String? declared, String device) {
  final tag = _tag(declared);
  if (device.isEmpty) return 0;
  if (tag.isEmpty) return 2;
  if (tag == device) return 0;
  if (tag.split('-').first == device.split('-').first) return 1;
  return 3;
}

/// One line of a transcript.
class TranscriptSegment {
  const TranscriptSegment({
    required this.start,
    required this.text,
    this.end,
    this.speaker,
  });

  /// When it starts being said. Zero (and meaningless) in a static transcript.
  final Duration start;
  final Duration? end;
  final String? speaker;
  final String text;

  @override
  String toString() => 'TranscriptSegment($start, $speaker, $text)';
}

/// A parsed transcript. [synced] segments are in time order, so the playback
/// position says which one is current; a static transcript (HTML, plain text)
/// is a list of paragraphs without times.
class Transcript {
  const Transcript({required this.segments, required this.synced});

  final List<TranscriptSegment> segments;
  final bool synced;
}

/// Index in [segments] (in time order) of the one being said at [position]:
/// the last that has started; -1 before the first. Binary search.
int transcriptSegmentIndexAt(
  List<TranscriptSegment> segments,
  Duration position,
) {
  var low = 0;
  var high = segments.length - 1;
  var found = -1;
  while (low <= high) {
    final mid = (low + high) >> 1;
    if (segments[mid].start <= position) {
      found = mid;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  return found;
}

/// Finds the transcripts of an episode (S14). Nothing here throws.
/// What the generated transcripts take: the count and the bytes on disk.
class GeneratedTranscriptsUsage {
  const GeneratedTranscriptsUsage({required this.count, required this.bytes});

  final int count;
  final int bytes;

  @override
  bool operator ==(Object other) =>
      other is GeneratedTranscriptsUsage &&
      other.count == count &&
      other.bytes == bytes;

  @override
  int get hashCode => Object.hash(count, bytes);

  @override
  String toString() => 'GeneratedTranscriptsUsage($count, $bytes)';
}

abstract interface class EpisodeTranscripts {
  /// The transcript [ref] of [episode] of the podcast [feedUrl]: what was
  /// saved with the download if it is that file, else the memory cache, else
  /// the file over HTTP. Null when it cannot be had (no connection, too large,
  /// not a readable format); a transcript without segments when the file has
  /// no text.
  Future<Transcript?> load(Uri feedUrl, Episode episode, TranscriptRef ref);

  /// Saves the best transcript of a downloaded [episode] next to its
  /// download, so it works offline. Does nothing when the episode has none,
  /// one is already saved, or the episode is not downloaded.
  Future<void> saveForDownload(Uri feedUrl, Episode episode);

  /// Which of the feed's files of [episode] is saved with its download: the
  /// one the saved file says it is, when the episode still lists it; null when
  /// nothing readable is saved. Lets the view open the offline copy when the
  /// preferred file cannot be had.
  Future<TranscriptRef?> savedTranscript(Uri feedUrl, Episode episode);

  /// Keeps a transcript generated on this device (D34) as a WebVTT file in the
  /// generated store, outside the download's companion folder (transcripts
  /// more S4: it survives the deletion of the download), with the [language]
  /// and [model] that made it, and indexes it (source `generated`). Replaces
  /// an earlier generated one. The feed's transcript, when there is one,
  /// still wins: it is what is shown and keeps the search lines. False,
  /// saving nothing, when the transcript has no text or is too large or the
  /// disk refuses. Nothing here throws.
  Future<bool> saveGenerated(
    Uri feedUrl,
    Episode episode,
    List<TranscriptSegment> segments, {
    String? language,
    String? model,
  });

  /// The transcript generated on this device for [episode], or null when there
  /// is none. Works whether or not the episode is downloaded. Reading it does
  /// not mark anything opened; it indexes it again when its rows are missing
  /// (after an unsubscribe and a resubscribe).
  Future<Transcript?> generatedTranscript(Uri feedUrl, Episode episode);

  /// Deletes the generated transcript of [episode]: the file and its search
  /// rows (the feed's rows are never touched). Nothing here throws.
  Future<void> deleteGenerated(Uri feedUrl, Episode episode);

  /// Deletes every generated transcript, files and search rows. Nothing here
  /// throws.
  Future<void> deleteAllGenerated();

  /// How many generated transcripts are kept and how much space they use.
  Future<GeneratedTranscriptsUsage> generatedUsage();

  /// Start-up pass: moves generated transcripts that earlier versions saved
  /// beside a download into the generated store (once: the old file is
  /// removed), and indexes every kept transcript whose rows are missing.
  /// Nothing here throws.
  Future<void> syncGenerated();
}

/// The transcript language the user chose for a podcast, kept on this device.
abstract interface class TranscriptPreferences {
  Future<String?> language(Uri feedUrl);

  Future<void> setLanguage(Uri feedUrl, String? language);
}
