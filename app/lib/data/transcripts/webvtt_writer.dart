/// Writes a WebVTT file (T4 of `odd/tasks/on-device-transcription.md`, S4)
/// from the segments the on-device engine produced, so a generated transcript
/// is stored and read like any feed transcript.
library;

import '../../domain/transcript.dart';

/// A cue without an end that has nothing after it lasts this long.
const _lastCue = Duration(seconds: 2);

/// One subtitle cue: what a WebVTT or SubRip file lists.
class TranscriptCue {
  const TranscriptCue(this.start, this.end, this.text);

  final Duration start;
  final Duration end;
  final String text;
}

/// The cues of [segments] (in time order), shared by the WebVTT and SubRip
/// writers. Times are rounded to the millisecond. A segment without an end
/// ends where the next one starts (the last one lasts two seconds); an end
/// that is not after the start is moved to one millisecond after it. Text is
/// collapsed to one line (a cue ends at a blank line) and `-->` becomes `->`
/// (it would start a timing line). Segments with no text are left out.
List<TranscriptCue> transcriptCues(List<TranscriptSegment> segments) {
  final cues = <TranscriptCue>[];
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    final text = segment.text
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .join(' ')
        .replaceAll('-->', '->');
    if (text.isEmpty) continue;
    final start = _roundToMillisecond(segment.start);
    var end = _roundToMillisecond(
      segment.end ??
          (i + 1 < segments.length
              ? segments[i + 1].start
              : segment.start + _lastCue),
    );
    if (end <= start) end = start + const Duration(milliseconds: 1);
    cues.add(TranscriptCue(start, end, text));
  }
  return cues;
}

Duration _roundToMillisecond(Duration d) =>
    Duration(milliseconds: (d.inMicroseconds / 1000).round());

/// The WebVTT text of [segments] (in time order): the `WEBVTT` header and one
/// cue each (see [transcriptCues]).
String encodeWebVtt(List<TranscriptSegment> segments) {
  final out = StringBuffer('WEBVTT\n');
  for (final cue in transcriptCues(segments)) {
    out
      ..write('\n')
      ..write(_timestamp(cue.start))
      ..write(' --> ')
      ..write(_timestamp(cue.end))
      ..write('\n')
      ..write(cue.text)
      ..write('\n');
  }
  return out.toString();
}

String _timestamp(Duration d) {
  final ms = d.inMilliseconds < 0 ? 0 : d.inMilliseconds;
  String two(int v) => v.toString().padLeft(2, '0');
  final h = ms ~/ 3600000;
  final m = ms ~/ 60000 % 60;
  final s = ms ~/ 1000 % 60;
  return '${two(h)}:${two(m)}:${two(s)}.${(ms % 1000).toString().padLeft(3, '0')}';
}
