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

/// What the app keeps of transcript text for search. Nothing here throws.
abstract interface class TranscriptIndex {
  /// Replaces the lines of one episode with those of [transcript]. Only an
  /// episode that is stored and whose podcast is subscribed is indexed.
  Future<void> replace(Uri feedUrl, String guid, Transcript transcript);

  /// Whether the episode has indexed lines.
  Future<bool> has(Uri feedUrl, String guid);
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
/// returned as it is, trimmed.
String transcriptSnippet(
  String text,
  List<String> words, {
  int max = transcriptSnippetLength,
}) {
  final t = text.trim();
  if (t.length <= max) return t;
  var at = 0;
  final folded = foldForSearch(t);
  // Folding can change the length (rare letters): then positions do not map
  // back and the snippet starts at the beginning.
  if (folded.length == t.length) {
    var first = -1;
    for (final w in words) {
      final i = folded.indexOf(w);
      if (i >= 0 && (first < 0 || i < first)) first = i;
    }
    if (first > 0) at = first;
  }
  var from = at > 40 ? at - 40 : 0;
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

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
