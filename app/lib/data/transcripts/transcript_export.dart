/// Formats a transcript for sharing (transcripts more S5): plain text,
/// SubRip and WebVTT, and the file names they are shared under.
///
/// Pure Dart; the share sheet and clipboard live in the UI.
library;

import '../../domain/transcript.dart';
import 'webvtt_writer.dart';

/// The longest episode title kept in a file name, in characters.
const _maxNameChars = 80;

String _oneLine(String text) =>
    text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

String _withSpeaker(TranscriptSegment segment, String text) {
  final speaker = segment.speaker == null ? '' : _oneLine(segment.speaker!);
  return speaker.isEmpty ? text : '$speaker: $text';
}

/// The text of [segments], one line each (`Speaker: text` when it has a
/// speaker; segments with no text are left out), each ending in a newline.
/// With [episodeTitle] and/or [podcastTitle], a header of those lines and a
/// blank line comes first. No segments with text give an empty string.
String toPlainText(
  List<TranscriptSegment> segments, {
  String? episodeTitle,
  String? podcastTitle,
}) {
  final lines = <String>[
    for (final segment in segments)
      if (_oneLine(segment.text).isNotEmpty)
        _withSpeaker(segment, _oneLine(segment.text)),
  ];
  if (lines.isEmpty) return '';
  final header = [
    for (final title in [episodeTitle, podcastTitle])
      if (title != null && _oneLine(title).isNotEmpty) _oneLine(title),
  ];
  return '${header.isEmpty ? '' : '${header.join('\n')}\n\n'}'
      '${lines.join('\n')}\n';
}

/// The SubRip file of [segments] (timed, in time order): per cue its number,
/// `HH:MM:SS,mmm --> HH:MM:SS,mmm`, the text (with the speaker) and a blank
/// line. Timing rules are those of [transcriptCues]. No cues give an empty
/// string.
String toSrt(List<TranscriptSegment> segments) {
  final out = StringBuffer();
  final cues = transcriptCues(_withSpeakers(segments));
  for (var i = 0; i < cues.length; i++) {
    final cue = cues[i];
    out
      ..write(i + 1)
      ..write('\n')
      ..write(_srtTime(cue.start))
      ..write(' --> ')
      ..write(_srtTime(cue.end))
      ..write('\n')
      ..write(cue.text)
      ..write('\n\n');
  }
  return out.toString();
}

/// The WebVTT file of [segments]: the same one the generated store writes,
/// with the speaker in front of the text.
String toVtt(List<TranscriptSegment> segments) =>
    encodeWebVtt(_withSpeakers(segments));

/// [segments] with the speaker moved into the text (the cue formats of this
/// app have no speaker field).
List<TranscriptSegment> _withSpeakers(List<TranscriptSegment> segments) => [
  for (final segment in segments)
    TranscriptSegment(
      start: segment.start,
      end: segment.end,
      text: _withSpeaker(segment, segment.text),
    ),
];

String _srtTime(Duration d) {
  final ms = d.inMilliseconds < 0 ? 0 : d.inMilliseconds;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:'
      '${two(ms ~/ 1000 % 60)},${(ms % 1000).toString().padLeft(3, '0')}';
}

/// The file name for sharing the transcript of [title] as `.<extension>`: the
/// title without control characters, path separators or characters Windows
/// reserves (each becomes a space; runs of spaces collapse), without leading
/// or trailing spaces and dots, at most 80 characters; `transcript` when
/// nothing is left.
String exportFileName(String title, String extension) {
  var name = title
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f/\\:*?"<>|]'), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .join(' ');
  final runes = name.runes.toList();
  if (runes.length > _maxNameChars) {
    name = String.fromCharCodes(runes.take(_maxNameChars));
  }
  name = name.replaceAll(RegExp(r'^[\s.]+|[\s.]+$'), '');
  return '${name.isEmpty ? 'transcript' : name}.$extension';
}
