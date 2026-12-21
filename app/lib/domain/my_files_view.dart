/// How the My files list is ordered and grouped (I42, S10, S12). Pure Dart.
library;

import 'episode_state_repository.dart' show EpisodeState;
import 'local_files.dart';

/// The order of the files (inside each group when grouped).
enum LocalFileSort {
  /// Newest import first (the default).
  recent,

  /// A to Z by the title shown.
  title,

  /// Longest first; files whose duration is unknown go last.
  duration,

  /// Started and unfinished files first, then the rest, newest first.
  inProgress,
}

/// What the files are grouped by.
enum LocalFileGroupBy {
  /// No groups (the default).
  none,
  album,
  artist,
  status,
}

/// Where the listener is with a file.
enum LocalFileStatus { inProgress, unplayed, played }

/// The status of a file from its saved [state] (null: never touched).
LocalFileStatus localFileStatus(EpisodeState? state) {
  if (state == null) return LocalFileStatus.unplayed;
  if (state.played) return LocalFileStatus.played;
  return state.position > Duration.zero
      ? LocalFileStatus.inProgress
      : LocalFileStatus.unplayed;
}

/// The device's choice for the list: the order, the grouping, and which
/// groups are open, per grouping mode and group key. Groups start collapsed:
/// only the open ones are kept.
class MyFilesView {
  const MyFilesView({
    this.sort = LocalFileSort.recent,
    this.group = LocalFileGroupBy.none,
    this.expanded = const {},
  });

  final LocalFileSort sort;
  final LocalFileGroupBy group;

  /// The keys ([LocalFileGroup.key]) of the open groups, by grouping mode.
  final Map<LocalFileGroupBy, Set<String>> expanded;

  bool isExpanded(LocalFileGroupBy mode, String key) =>
      expanded[mode]?.contains(key) ?? false;

  MyFilesView copyWith({
    LocalFileSort? sort,
    LocalFileGroupBy? group,
    Map<LocalFileGroupBy, Set<String>>? expanded,
  }) => MyFilesView(
    sort: sort ?? this.sort,
    group: group ?? this.group,
    expanded: expanded ?? this.expanded,
  );
}

/// One group of the list.
class LocalFileGroup {
  const LocalFileGroup({
    required this.key,
    required this.files,
    this.name,
    this.status,
  });

  /// Identifies the group inside its grouping mode: the album or artist name,
  /// `''` for the files without one, the [LocalFileStatus] name.
  final String key;

  /// The album or artist; null for the group of files without one (the UI
  /// says "No album" / "No artist").
  final String? name;

  /// Set for the groups of [LocalFileGroupBy.status].
  final LocalFileStatus? status;
  final List<LocalFile> files;
}

int _recent(LocalFile a, LocalFile b) {
  final byDate = b.addedAt.compareTo(a.addedAt);
  return byDate != 0 ? byDate : a.id.compareTo(b.id);
}

/// [files] in [sort] order. [states] holds the saved state by file id.
List<LocalFile> sortLocalFiles(
  Iterable<LocalFile> files,
  Map<String, EpisodeState> states,
  LocalFileSort sort,
) {
  final list = files.toList();
  bool started(LocalFile f) =>
      localFileStatus(states[f.id]) == LocalFileStatus.inProgress;
  int compare(LocalFile a, LocalFile b) {
    switch (sort) {
      case LocalFileSort.recent:
        return _recent(a, b);
      case LocalFileSort.title:
        final byTitle = a.displayTitle.toLowerCase().compareTo(
          b.displayTitle.toLowerCase(),
        );
        return byTitle != 0 ? byTitle : _recent(a, b);
      case LocalFileSort.duration:
        final da = a.duration, db = b.duration;
        if (da != db) {
          if (da == null) return 1;
          if (db == null) return -1;
          return db.compareTo(da);
        }
        return _recent(a, b);
      case LocalFileSort.inProgress:
        if (started(a) != started(b)) return started(a) ? -1 : 1;
        return _recent(a, b);
    }
  }

  return list..sort(compare);
}

/// [files] in groups by [by] (not [LocalFileGroupBy.none]), each sorted by
/// [sort]. Albums and artists go A to Z with the files that have none last;
/// statuses go In progress, Unplayed, Played, leaving out the empty ones.
List<LocalFileGroup> groupLocalFiles(
  Iterable<LocalFile> files,
  Map<String, EpisodeState> states,
  LocalFileGroupBy by,
  LocalFileSort sort,
) {
  assert(by != LocalFileGroupBy.none, 'nothing to group by');
  final sorted = sortLocalFiles(files, states, sort);
  if (by == LocalFileGroupBy.status) {
    return [
      for (final status in LocalFileStatus.values)
        if (sorted.any((f) => localFileStatus(states[f.id]) == status))
          LocalFileGroup(
            key: status.name,
            status: status,
            files: [
              for (final f in sorted)
                if (localFileStatus(states[f.id]) == status) f,
            ],
          ),
    ];
  }
  final byName = <String, List<LocalFile>>{};
  for (final f in sorted) {
    (byName[_tag(f, by) ?? ''] ??= []).add(f);
  }
  final names = byName.keys.where((n) => n.isNotEmpty).toList()
    ..sort((a, b) {
      final byCase = a.toLowerCase().compareTo(b.toLowerCase());
      return byCase != 0 ? byCase : a.compareTo(b);
    });
  return [
    for (final name in names)
      LocalFileGroup(key: name, name: name, files: byName[name]!),
    if (byName.containsKey('')) LocalFileGroup(key: '', files: byName['']!),
  ];
}

/// The album or artist of [f] for grouping by [by], trimmed; null when it has
/// none (blank counts as none).
String? _tag(LocalFile f, LocalFileGroupBy by) {
  final text = (by == LocalFileGroupBy.album ? f.album : f.artist)?.trim();
  return text == null || text.isEmpty ? null : text;
}

/// The keys of the groups [files] make for each grouping mode: what exists
/// now, for forgetting the open state of groups that are gone.
Map<LocalFileGroupBy, Set<String>> localFileGroupKeys(
  Iterable<LocalFile> files,
  Map<String, EpisodeState> states,
) => {
  LocalFileGroupBy.album: {
    for (final f in files) _tag(f, LocalFileGroupBy.album) ?? '',
  },
  LocalFileGroupBy.artist: {
    for (final f in files) _tag(f, LocalFileGroupBy.artist) ?? '',
  },
  LocalFileGroupBy.status: {
    for (final f in files) localFileStatus(states[f.id]).name,
  },
};
