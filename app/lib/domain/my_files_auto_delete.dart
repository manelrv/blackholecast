/// Automatic deletion of My files (I42, S9). Pure Dart: the rules only; the
/// deletion itself goes through `LocalFileLibrary.delete`.
///
/// A file here is the user's only copy, so the rules lean towards keeping:
///
/// * Both settings default to Never.
/// * Only a file with a clear status is ever deleted: *played* (finished) by
///   the played rule, *unplayed* (never started) by the unplayed rule. A file
///   in progress is neither.
/// * A day is 24 hours of the instant (never a calendar day), so the time zone
///   and daylight saving time change nothing. A boundary is inclusive: a file
///   finished exactly 7 x 24 h ago is due.
/// * Unplayed files are listed in "Will be deleted soon" for [autoDeleteWarning]
///   before they go. The window is observed, not assumed: the first time a file
///   qualifies for the list it gets a *mark* (the time), and it can be deleted
///   only [autoDeleteWarning] after that mark, even when its age says it is
///   long overdue (for example an old file when the setting is turned on).
/// * Keep exempts a file from every automatic deletion, for good.
/// * The file loaded in the player is never deleted.
/// * Fail closed: marks that cannot be read ([AutoDeleteMarks.corrupt]) delete
///   nothing, write nothing and list nothing until a clean row exists (a Keep
///   could be inside the unreadable row); a mark from before the file was added
///   or from the future is no mark; a played file with a saved position is being
///   played again and is not due.
library;

import 'episode_state_repository.dart' show EpisodeState;
import 'local_files.dart';
import 'my_files_view.dart' show LocalFileStatus, localFileStatus;

/// How long an unplayed file stays in "Will be deleted soon" before it can be
/// deleted.
const autoDeleteWarning = Duration(days: 7);

/// What happens to a file once it is played (finished).
enum PlayedFilesRule {
  never(null),
  whenFinished(Duration.zero),
  afterOneDay(Duration(days: 1)),
  afterSevenDays(Duration(days: 7)),
  afterThirtyDays(Duration(days: 30));

  const PlayedFilesRule(this.delay);

  /// Time after finishing; null for [never].
  final Duration? delay;
}

/// What happens to a file that was never played.
enum UnplayedFilesRule {
  never(null),
  afterThirtyDays(Duration(days: 30)),
  afterSixtyDays(Duration(days: 60)),
  afterNinetyDays(Duration(days: 90));

  const UnplayedFilesRule(this.age);

  /// Time after the file was added; null for [never].
  final Duration? age;
}

/// The two device-only settings.
class AutoDeleteSettings {
  const AutoDeleteSettings({
    this.played = PlayedFilesRule.never,
    this.unplayed = UnplayedFilesRule.never,
  });

  final PlayedFilesRule played;
  final UnplayedFilesRule unplayed;

  bool get isOn =>
      played != PlayedFilesRule.never || unplayed != UnplayedFilesRule.never;

  AutoDeleteSettings copyWith({
    PlayedFilesRule? played,
    UnplayedFilesRule? unplayed,
  }) => AutoDeleteSettings(
    played: played ?? this.played,
    unplayed: unplayed ?? this.unplayed,
  );

  @override
  bool operator ==(Object other) =>
      other is AutoDeleteSettings &&
      other.played == played &&
      other.unplayed == unplayed;

  @override
  int get hashCode => Object.hash(played, unplayed);
}

/// What the device remembers per file: when it first entered the warning list
/// (UTC) and which files the user chose to keep.
class AutoDeleteMarks {
  const AutoDeleteMarks({this.warned = const {}, this.kept = const {}})
    : corrupt = false;

  /// What a stored row that cannot be read stands for: it may hold Keeps, so
  /// nothing is deleted, listed or written while it is there.
  const AutoDeleteMarks.corrupt()
    : warned = const {},
      kept = const {},
      corrupt = true;

  final Map<String, DateTime> warned;
  final Set<String> kept;

  /// The stored row is unreadable (see the constructor).
  final bool corrupt;

  @override
  bool operator ==(Object other) =>
      other is AutoDeleteMarks &&
      other.corrupt == corrupt &&
      other.warned.length == warned.length &&
      other.warned.entries.every((e) => warned[e.key] == e.value) &&
      other.kept.length == kept.length &&
      other.kept.containsAll(kept);

  @override
  int get hashCode => Object.hash(warned.length, kept.length, corrupt);
}

/// A file in "Will be deleted soon".
class SoonDeleted {
  const SoonDeleted({
    required this.file,
    required this.deleteAt,
    required this.daysLeft,
    this.due = false,
  });

  final LocalFile file;

  /// Its time has come (it was marked a week ago and is old enough): only the
  /// next pass, or the player letting go of it, is missing.
  final bool due;

  /// The earliest time it can be deleted.
  final DateTime deleteAt;

  /// Whole days until [deleteAt], rounded up, at least 1.
  final int daysLeft;
}

/// What one pass finds: what is listed, what is due, and how the stored marks
/// change.
class AutoDeleteReview {
  const AutoDeleteReview({
    required this.soon,
    required this.delete,
    required this.newWarned,
    required this.dropWarned,
    required this.dropKept,
  });

  /// "Will be deleted soon", soonest first.
  final List<SoonDeleted> soon;

  /// Ids due for deletion now (never one that is loaded).
  final List<String> delete;

  /// Listed files with no mark yet: mark them with the current time.
  final Set<String> newWarned;

  /// Marks to remove: the file no longer qualifies or no longer exists.
  final Set<String> dropWarned;

  /// Keeps of files that no longer exist.
  final Set<String> dropKept;

  /// Nothing to show, record or delete.
  static const none = AutoDeleteReview(
    soon: [],
    delete: [],
    newWarned: {},
    dropWarned: {},
    dropKept: {},
  );
}

/// The one evaluation of the rules at the instant [now] (see the library
/// comment), for [files] with their [states] by id. [loadedId] is the file the
/// player holds; it is never due.
AutoDeleteReview reviewAutoDelete({
  required List<LocalFile> files,
  required Map<String, EpisodeState> states,
  required AutoDeleteSettings settings,
  required AutoDeleteMarks marks,
  required DateTime now,
  String? loadedId,
}) {
  if (marks.corrupt) return AutoDeleteReview.none;
  final soon = <SoonDeleted>[];
  final delete = <String>[];
  final newWarned = <String>{};
  final dropWarned = <String>{};
  final ids = {for (final f in files) f.id};
  final instant = now.toUtc();
  final playedDelay = settings.played.delay;
  final unplayedAge = settings.unplayed.age;

  for (final file in files) {
    final id = file.id;
    final kept = marks.kept.contains(id);
    final state = states[id];
    final status = localFileStatus(state);
    var listed = false;

    if (!kept &&
        status == LocalFileStatus.played &&
        // A saved position on a played file is a second listening, not a
        // finished file.
        state?.position == Duration.zero &&
        playedDelay != null &&
        id != loadedId) {
      final playedAt = state?.playedAt;
      final due = playedDelay == Duration.zero
          ? true
          : playedAt != null && !instant.isBefore(playedAt.add(playedDelay));
      if (due) delete.add(id);
    }

    if (!kept && status == LocalFileStatus.unplayed && unplayedAge != null) {
      final age = file.addedAt.toUtc().add(unplayedAge);
      if (!instant.isBefore(age.subtract(autoDeleteWarning))) {
        listed = true;
        // A mark from before the file existed or from the future proves
        // nothing: the window starts again.
        final stored = marks.warned[id];
        final warnedAt =
            stored != null &&
                !stored.isBefore(file.addedAt.toUtc()) &&
                !stored.isAfter(instant)
            ? stored
            : null;
        final from = (warnedAt ?? instant).add(autoDeleteWarning);
        final deleteAt = from.isAfter(age) ? from : age;
        if (warnedAt == null) newWarned.add(id);
        final left = deleteAt.difference(instant).inMicroseconds;
        const dayMicros = 24 * 3600 * 1000000;
        final due = warnedAt != null && !instant.isBefore(deleteAt);
        soon.add(
          SoonDeleted(
            file: file,
            deleteAt: deleteAt,
            daysLeft: left <= 0 ? 1 : (left + dayMicros - 1) ~/ dayMicros,
            due: due,
          ),
        );
        if (due && id != loadedId) delete.add(id);
      }
    }

    if (!listed && marks.warned.containsKey(id)) dropWarned.add(id);
  }

  dropWarned.addAll(marks.warned.keys.where((id) => !ids.contains(id)));
  soon.sort((a, b) {
    final byTime = a.deleteAt.compareTo(b.deleteAt);
    if (byTime != 0) return byTime;
    final byTitle = a.file.displayTitle.toLowerCase().compareTo(
      b.file.displayTitle.toLowerCase(),
    );
    return byTitle != 0 ? byTitle : a.file.id.compareTo(b.file.id);
  });
  return AutoDeleteReview(
    soon: soon,
    delete: delete,
    newWarned: newWarned,
    dropWarned: dropWarned,
    dropKept: marks.kept.where((id) => !ids.contains(id)).toSet(),
  );
}
