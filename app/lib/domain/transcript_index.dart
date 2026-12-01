/// The searchable form of a transcript (T1 of `odd/tasks/transcripts.md`,
/// S3, S4): [transcriptLines] cuts a parsed [Transcript] into the lines the
/// full-text index holds, and [transcriptSnippet] trims a line around a match.
///
/// Pure Dart: the stored implementation is `DriftTranscriptIndex`.
library;

import 'library_view.dart' show foldForSearch;
import 'transcript.dart';

/// A closed line is at least this long (characters) once a timed line is
/// complete: merging stops here.
const transcriptLineTarget = 100;

/// A line that ends a sentence (`. ! ? …`) is closed when it has this many
/// characters, so a lone "Hola." does not become a line of its own.
const transcriptLineSentenceMin = 30;

/// A timed line never spans more than this: a hit's time stays close to the
/// words found.
const transcriptLineMaxSpan = Duration(seconds: 15);

/// The characters a snippet shows at most (without its ellipses).
const transcriptSnippetLength = 120;

/// One searchable line: [start] is when it starts being said, null in a static
/// (HTML or plain text) transcript.
class TranscriptLine {
  const TranscriptLine(this.start, this.text);

  final Duration? start;
  final String text;

  @override
  String toString() => 'TranscriptLine($start, $text)';
}

/// Where the indexed lines of an episode came from; decides what deleting a
/// download does to them (see [TranscriptIndex]).
enum TranscriptSource {
  /// The transcript saved beside the download, never opened in the sheet: the
  /// lines go with the download.
  download,

  /// A transcript the listener opened in the sheet (a streamed episode's, or
  /// the saved one of a download): the text is known to them, so the lines
  /// stay when a download is deleted.
  opened,

  /// Nothing is held: the episode was refused (not stored, or its podcast is
  /// not subscribed). Dropped by the next refresh of a subscribed feed, so the
  /// file is tried again.
  refused,

  /// A transcript generated on this device, kept in the generated store
  /// (transcripts more S4). Deleting a download never removes these lines;
  /// an unsubscribe does (the index follows the subscriptions) and the next
  /// start-up pass, or opening the transcript, indexes the kept file again.
  /// Stored in the existing text column `transcript_indexed.source`: no schema
  /// change.
  generated,
}

/// What the index knows of one episode (its row in `transcript_indexed`):
/// [source] of the lines, how many ([lineCount], 0 for a file with no text or
/// a refused episode: the negative cache) and which file they are from
/// ([stamp], see `TranscriptsService`).
class TranscriptIndexEntry {
  const TranscriptIndexEntry(this.source, this.lineCount, this.stamp);

  final TranscriptSource source;
  final int lineCount;
  final String stamp;

  @override
  String toString() => 'TranscriptIndexEntry($source, $lineCount, $stamp)';
}

/// What the app keeps of transcript text for search. Nothing here throws
/// except on a database failure (callers catch: search is optional).
abstract interface class TranscriptIndex {
  /// Replaces the lines of one episode with those of [transcript], recording
  /// their [source] and the [stamp] of the file they are from. Lines are
  /// written only for an episode that is stored and whose podcast is
  /// subscribed; otherwise (or when the file has no lines) no lines are kept
  /// and the episode is recorded with line count 0 (the negative cache).
  Future<void> replace(
    Uri feedUrl,
    String guid,
    Transcript transcript, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  });

  /// What is known of the episode, null when it was never looked at.
  Future<TranscriptIndexEntry?> entry(Uri feedUrl, String guid);

  /// Removes the rows of the episode when they are the generated
  /// transcript's ([TranscriptSource.generated]); any other source stays.
  Future<void> removeGenerated(Uri feedUrl, String guid);

  /// The listener opened the transcript the lines are from: they now count as
  /// known to them ([TranscriptSource.opened]).
  Future<void> markOpened(Uri feedUrl, String guid);
}

String _collapse(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

bool _endsSentence(String text) =>
    text.endsWith('.') ||
    text.endsWith('!') ||
    text.endsWith('?') ||
    text.endsWith('…');

/// The lines of [transcript]. A static transcript is one line per paragraph,
/// with no time. A timed one merges consecutive cues while the speaker is the
/// same, the line is shorter than [transcriptLineTarget], a finished sentence
/// has not closed it ([transcriptLineSentenceMin]) and the line would not span
/// more than [transcriptLineMaxSpan]; a line starts when its first cue does.
/// Blank cues are dropped and white space collapsed.
List<TranscriptLine> transcriptLines(Transcript transcript) {
  final lines = <TranscriptLine>[];
  if (!transcript.synced) {
    for (final s in transcript.segments) {
      final text = _collapse(s.text);
      if (text.isNotEmpty) lines.add(TranscriptLine(null, text));
    }
    return lines;
  }
  Duration? start;
  String? speaker;
  var text = '';
  void close() {
    if (start != null && text.isNotEmpty) {
      lines.add(TranscriptLine(start, text));
    }
    start = null;
    text = '';
  }

  for (final s in transcript.segments) {
    final piece = _collapse(s.text);
    if (piece.isEmpty) continue;
    final open = start;
    if (open != null) {
      final closed =
          text.length >= transcriptLineTarget ||
          (text.length >= transcriptLineSentenceMin && _endsSentence(text)) ||
          s.speaker != speaker ||
          s.start - open > transcriptLineMaxSpan;
      if (closed) close();
    }
    if (start == null) {
      start = s.start;
      speaker = s.speaker;
    }
    text = text.isEmpty ? piece : '$text $piece';
  }
  close();
  return lines;
}

/// [text] trimmed to about [max] characters around the first of the folded
/// query [words] it contains (case and accents ignored), with an ellipsis on
/// each cut side; at a word boundary where there is one. A short text is
/// returned as it is, trimmed. The snippet never starts or ends inside a
/// surrogate pair (an emoji).
///
/// The match is looked for in the text folded rune by rune, each folded
/// character remembering the rune it came from, so lower-casing that changes
/// a length does not move it. SQLite folds more letters than [foldForSearch]
/// (`ḉ` is `c` to it): when no word is found, a letter the app does not know
/// how to fold matches any Latin letter of the word.
String transcriptSnippet(
  String text,
  List<String> words, {
  int max = transcriptSnippetLength,
}) {
  final t = text.trim();
  if (t.length <= max) return t;
  final at = _matchOffset(t, words);
  var from = at > 40 ? at - 40 : 0;
  // Not inside a pair: start at the high surrogate.
  if (from > 0 && _isLowSurrogate(t.codeUnitAt(from))) from--;
  if (from > 0) {
    final space = t.indexOf(' ', from);
    if (space >= 0 && space < at) from = space + 1;
  }
  var end = from + max;
  if (end >= t.length) {
    end = t.length;
  } else {
    final space = t.lastIndexOf(' ', end);
    if (space > at && space > from) end = space;
    if (_isHighSurrogate(t.codeUnitAt(end - 1))) end--;
  }
  return '${from > 0 ? '…' : ''}${t.substring(from, end).trim()}'
      '${end < t.length ? '…' : ''}';
}

/// The offset in [t] of the first folded query word found, 0 when none is.
int _matchOffset(String t, List<String> words) {
  final folded = StringBuffer();
  final origin = <int>[];
  var offset = 0;
  for (final rune in t.runes) {
    final piece = foldForSearch(String.fromCharCode(rune));
    for (var i = 0; i < piece.length; i++) {
      origin.add(offset);
    }
    folded.write(piece);
    offset += rune > 0xFFFF ? 2 : 1;
  }
  final f = folded.toString();
  var first = -1;
  for (final w in words) {
    final i = f.indexOf(w);
    if (i >= 0 && (first < 0 || origin[i] < first)) first = origin[i];
  }
  if (first >= 0) return first;
  for (final w in words) {
    for (var i = 0; i + w.length <= f.length; i++) {
      var found = true;
      for (var j = 0; j < w.length && found; j++) {
        final c = f.codeUnitAt(i + j), q = w.codeUnitAt(j);
        found = c == q || (c > 127 && q < 128);
      }
      if (found) {
        if (first < 0 || origin[i] < first) first = origin[i];
        break;
      }
    }
  }
  return first < 0 ? 0 : first;
}

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
