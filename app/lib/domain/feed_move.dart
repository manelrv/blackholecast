/// Rules for moving from a feed the show abandoned to its newer feed (D47,
/// `odd/tasks/abandoned-feed-notice.md`). Nothing is stored here.
library;

import 'library_view.dart' show foldForSearch;
import 'podcast.dart';

/// Whether a feed whose newest episode is from [newest] stopped publishing:
/// more than 6 calendar months before [now] (S1). A feed without dated
/// episodes is never called abandoned.
bool isAbandoned(DateTime? newest, DateTime now) {
  if (newest == null) return false;
  final utc = now.toUtc();
  // Day 0 of the month after the target is the target's last day.
  final lastDay = DateTime.utc(utc.year, utc.month - 5, 0).day;
  final limit = DateTime.utc(
    utc.year,
    utc.month - 6,
    utc.day < lastDay ? utc.day : lastDay,
    utc.hour,
    utc.minute,
    utc.second,
    utc.millisecond,
    utc.microsecond,
  );
  return newest.isBefore(limit);
}

/// Whether two titles and authors name the same show: the same title folded
/// (case, accents, outer spaces), and the same folded author unless one of
/// them gives none (a missing author does not tell shows apart).
bool sameShow(String titleA, String? authorA, String titleB, String? authorB) {
  if (foldForSearch(titleA.trim()) != foldForSearch(titleB.trim())) {
    return false;
  }
  final x = authorA?.trim(), y = authorB?.trim();
  if (x == null || x.isEmpty || y == null || y.isEmpty) return true;
  return foldForSearch(x) == foldForSearch(y);
}

/// For the episodes of the old feed [from], the guid of the same episode in
/// the new feed [to] (S4): the same guid first, then the same audio URL, then
/// the same folded title published the same UTC day. An audio URL or title
/// and day that two episodes of either feed share matches nothing (so the
/// result never depends on episode order), and each episode of [to] is
/// matched once at most. Old episodes without a match are absent.
Map<String, String> matchEpisodes(List<Episode> from, List<Episode> to) {
  final matched = <String, String>{};
  final used = <String>{};
  final guids = {for (final e in to) e.guid};
  for (final e in from) {
    if (guids.contains(e.guid)) {
      matched[e.guid] = e.guid;
      used.add(e.guid);
    }
  }
  // Audio URL for every old episode first, so it wins over title and day.
  // A key must be unique on both sides, so the result never depends on the
  // order of the episodes.
  for (final keyOf in [_audio, _titleAndDay]) {
    final fresh = _unique(to, keyOf);
    for (final MapEntry(key: key, value: old) in _unique(from, keyOf).entries) {
      final guid = fresh[key];
      if (guid == null || matched.containsKey(old) || used.contains(guid)) {
        continue;
      }
      matched[old] = guid;
      used.add(guid);
    }
  }
  return matched;
}

/// The guid of each key that exactly one episode of [episodes] has.
Map<String, String> _unique(
  List<Episode> episodes,
  String? Function(Episode) keyOf,
) {
  final found = <String, String?>{};
  for (final e in episodes) {
    final key = keyOf(e);
    if (key == null) continue;
    found[key] = found.containsKey(key) ? null : e.guid;
  }
  return {for (final entry in found.entries) entry.key: ?entry.value};
}

String _audio(Episode e) => e.enclosure.url.toString();

String? _titleAndDay(Episode e) {
  final at = e.publishedAt?.toUtc();
  if (at == null) return null;
  return '${foldForSearch(e.title.trim())}\n${at.year}-${at.month}-${at.day}';
}
