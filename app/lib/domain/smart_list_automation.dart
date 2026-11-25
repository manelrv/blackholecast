/// Smart list automation (S5 of the smart lists feature): which episodes a
/// list downloads and keeps, and which new episodes a list notifies about.
///
/// Pure Dart over [evaluateSmartList]; the data layer feeds it and acts on
/// the result (`DriftAutoDownloader`, `DriftDownloadManager`, the background
/// refresh).
library;

import 'download.dart';
import 'episode_state_repository.dart';
import 'smart_list.dart';

/// The episodes [list] wants downloaded and kept: its auto-download is on, and
/// they are the first `keep` of its episodes, in list order, that are not
/// played and not archived (a list never downloads those, whatever its
/// filters show). Empty for a list without auto-download (or without `keep`)
/// and for a tombstone.
List<SmartListEpisode> smartListAutoDownloadPicks(
  SmartList list, {
  required Iterable<SmartListEpisode> episodes,
  Map<EpisodeRef, EpisodeState> states = const {},
  Set<EpisodeRef> archived = const {},
  Iterable<EpisodeDownload> downloads = const [],
  Map<String, String> folderOf = const {},
  required DateTime now,
}) {
  final keep = list.definition.keep;
  if (list.removed || !list.definition.autoDownload || keep == null) {
    return const [];
  }
  final matches = evaluateSmartList(
    list.definition,
    episodes: episodes,
    states: states,
    archived: archived,
    downloads: downloads,
    folderOf: folderOf,
    now: now,
  );
  final picks = <SmartListEpisode>[];
  for (final item in matches) {
    final state = states[item.ref] ?? const EpisodeState();
    if (state.played || state.archived || archived.contains(item.ref)) {
      continue;
    }
    picks.add(item);
    if (picks.length == keep) break;
  }
  return picks;
}

/// The episodes kept by any of [lists]: the union of their
/// [smartListAutoDownloadPicks].
Set<EpisodeRef> smartListKeptRefs(
  Iterable<SmartList> lists, {
  required Iterable<SmartListEpisode> episodes,
  Map<EpisodeRef, EpisodeState> states = const {},
  Set<EpisodeRef> archived = const {},
  Iterable<EpisodeDownload> downloads = const [],
  Map<String, String> folderOf = const {},
  required DateTime now,
}) {
  final candidates = episodes.toList();
  return {
    for (final list in lists)
      for (final item in smartListAutoDownloadPicks(
        list,
        episodes: candidates,
        states: states,
        archived: archived,
        downloads: downloads,
        folderOf: folderOf,
        now: now,
      ))
        item.ref,
  };
}

/// How many new episodes entered a list that notifies.
class SmartListNewCount {
  const SmartListNewCount(this.name, this.count);

  final String name;
  final int count;

  @override
  bool operator ==(Object other) =>
      other is SmartListNewCount && other.name == name && other.count == count;

  @override
  int get hashCode => Object.hash(name, count);

  @override
  String toString() => 'SmartListNewCount($name, $count)';
}

/// For each of [lists] with `notify_new` on, how many of the [newRefs] it
/// shows now (the whole list as evaluated: filters, sort and limit). Lists
/// with no such episode are left out; the order of [lists] is kept.
List<SmartListNewCount> smartListNewCounts(
  Iterable<SmartList> lists,
  Set<EpisodeRef> newRefs, {
  required Iterable<SmartListEpisode> episodes,
  Map<EpisodeRef, EpisodeState> states = const {},
  Set<EpisodeRef> archived = const {},
  Iterable<EpisodeDownload> downloads = const [],
  Map<String, String> folderOf = const {},
  required DateTime now,
}) {
  if (newRefs.isEmpty) return const [];
  final candidates = episodes.toList();
  final counts = <SmartListNewCount>[];
  for (final list in lists) {
    if (list.removed || !list.definition.notifyNew) continue;
    final matches = evaluateSmartList(
      list.definition,
      episodes: candidates,
      states: states,
      archived: archived,
      downloads: downloads,
      folderOf: folderOf,
      now: now,
    );
    final count = matches.where((m) => newRefs.contains(m.ref)).length;
    if (count > 0) counts.add(SmartListNewCount(list.name, count));
  }
  return counts;
}
