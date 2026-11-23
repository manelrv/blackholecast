/// Parser of the Podcasting 2.0 JSON chapters format
/// (`podcast:chapters`, https://podcasting2.org/docs/podcast-namespace/1.0/chapters).
///
/// Pure Dart and defensive: whatever the input, the result is a list, never
/// an exception.
library;

import 'dart:convert';

import '../../domain/chapter.dart';

/// Most chapters kept from one document.
const maxChapters = 2000;

const _maxTitleLength = 300;

/// Start and end times above this many seconds are not believable (and would
/// overflow a [Duration] at the extreme).
const _maxSeconds = 10000000.0;

/// The chapters listed in [bytes], a UTF-8 JSON document, ordered by start.
/// Entries with `"toc": false` (not meant for the chapter list), without a
/// usable `startTime` or repeating an earlier start are left out. Malformed
/// input gives no chapters.
List<Chapter> parseJsonChapters(List<int> bytes) {
  try {
    final text = utf8.decode(bytes, allowMalformed: true);
    final root = jsonDecode(
      text.startsWith('\uFEFF') ? text.substring(1) : text,
    );
    if (root is! Map) return const [];
    final list = root['chapters'];
    if (list is! List) return const [];
    final chapters = <Chapter>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      if (entry['toc'] == false) continue;
      final start = _seconds(entry['startTime']);
      if (start == null) continue;
      final end = _seconds(entry['endTime']);
      chapters.add(
        Chapter(
          start: start,
          end: end != null && end > start ? end : null,
          title: _title(entry['title']),
          imageUrl: httpUrlOrNull(entry['img']),
          url: httpUrlOrNull(entry['url']),
        ),
      );
    }
    return normalizeChapters(chapters);
  } catch (_) {
    return const [];
  }
}

/// [chapters] ordered by start, without a second chapter at the same start
/// (the first one wins) and with at most [maxChapters].
List<Chapter> normalizeChapters(List<Chapter> chapters) {
  final sorted = [...chapters];
  // List.sort is not stable: the original index breaks ties.
  final index = {for (var i = 0; i < chapters.length; i++) chapters[i]: i};
  sorted.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : (index[a] ?? 0).compareTo(index[b] ?? 0);
  });
  final result = <Chapter>[];
  for (final chapter in sorted) {
    if (result.isNotEmpty && result.last.start == chapter.start) continue;
    result.add(chapter);
    if (result.length == maxChapters) break;
  }
  return result;
}

/// An absolute http(s) URL with a host, from a JSON value; null otherwise.
Uri? httpUrlOrNull(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  return scheme == 'http' || scheme == 'https' ? uri : null;
}

Duration? _seconds(Object? value) {
  if (value is! num || !value.isFinite) return null;
  if (value < 0 || value > _maxSeconds) return null;
  return Duration(microseconds: (value * 1000000).round());
}

String _title(Object? value) {
  if (value is! String) return '';
  final trimmed = value.trim();
  return trimmed.length <= _maxTitleLength
      ? trimmed
      : trimmed.substring(0, _maxTitleLength);
}
