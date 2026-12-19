import 'dart:async';

import 'episode_player.dart';
import 'episode_state_repository.dart';
import 'local_files.dart';
import 'my_files_auto_delete.dart';

/// Where the two settings and the per-file marks are kept (device only).
abstract interface class AutoDeleteStore {
  /// The settings; Never and Never when nothing was saved or it is unreadable.
  Stream<AutoDeleteSettings> watchSettings();
  Future<AutoDeleteSettings> readSettings();
  Future<void> writeSettings(AutoDeleteSettings settings);

  /// The marks; none when nothing was saved or it is unreadable.
  Stream<AutoDeleteMarks> watchMarks();
  Future<AutoDeleteMarks> readMarks();

  /// Replaces the marks by what [change] makes of the stored ones, as one step
  /// (two writers never lose each other's change). Writes nothing when the
  /// result equals what is stored.
  Future<void> updateMarks(
    AutoDeleteMarks Function(AutoDeleteMarks current) change,
  );

  /// Replaces the marks, whatever they are (even unreadable), by a clean row
  /// with no warnings and [kept] as the Keeps. The one way out of corrupt
  /// marks: the caller keeps every file there is.
  Future<void> resetMarks(Set<String> kept);
}

/// Runs the automatic deletion of My files (I42, S9): the rules are
/// [reviewAutoDelete]; this reads the library, the listening states, the
/// settings and the marks, records which files entered the warning list, and
/// deletes what is due through `LocalFileLibrary.deleteIf` (the one delete path
/// of My files: the same rows, queue, bookmark and transcript cleanup as the
/// menu's delete).
///
/// A pass runs when the app starts and resumes ([run], called by the app), when
/// a file of My files is marked played, and when the player lets go of a file
/// of My files (it could not be deleted while loaded). Passes are serialized
/// and idempotent. The last check and the delete are one step: the library runs
/// the check inside the delete's transaction, and the check reads the row (a
/// file with the same id but another added time or size is another file), the
/// listening state, the settings, the marks and the player's loaded file again,
/// so a change since the pass began (marked unplayed, loaded, kept, setting
/// changed, replaced) wins, and a Keep or a setting written meanwhile waits for
/// the delete to finish. Never deletes while an import runs. The player is
/// never unloaded: a loaded file is never deleted.
class MyFilesAutoDelete {
  MyFilesAutoDelete({
    required this._library,
    required this._states,
    required this._store,
    required this._player,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _loaded = _loadedId();
    _playedSub = _states.playedEvents.listen((event) {
      if (isLocalFeedUrl(event.feedUrl)) unawaited(run());
    });
    _playerSub = _player.states.listen((_) {
      final loaded = _loadedId();
      final released = _loaded;
      _loaded = loaded;
      if (released != null && released != loaded) unawaited(run());
    });
  }

  final LocalFileLibrary _library;
  final EpisodeStateRepository _states;
  final AutoDeleteStore _store;
  final EpisodePlayer _player;
  final DateTime Function() _clock;
  late final StreamSubscription<EpisodeRef> _playedSub;
  late final StreamSubscription<PlaybackState> _playerSub;
  String? _loaded;
  Future<void> _tail = Future.value();

  /// Files the screen saw leave the warning list whose marks the queued pass
  /// has not dropped yet: never deleted meanwhile.
  final _left = <String>{};
  var _disposed = false;

  /// The id of the file of My files the player holds (playing or not).
  String? _loadedId() {
    final state = _player.state;
    return isLocalFeedUrl(state.podcast?.feedUrl) ? state.episode?.guid : null;
  }

  /// A pass that records the warnings and deletes what is due. Never throws.
  Future<void> run() => _enqueue(deleting: true);

  /// A pass that only records which files entered the warning list (after a
  /// setting changed, or when the list is shown): deletes nothing. [left] are
  /// files the caller saw leave the list: their marks go first, whatever a
  /// fresh look says, so one that came back starts a new window.
  ///
  /// The exits take effect at once, in memory: a deleting pass that is already
  /// running consults [_left] in its last check, so a file the screen saw
  /// leave is not deleted on its old mark even if it has come back since.
  Future<void> updateWarnings({Set<String> left = const {}}) {
    _left.addAll(left);
    return _enqueue(deleting: false, left: left);
  }

  /// Writes a clean marks row in which every file there is now counts as kept
  /// (the way out of unreadable marks: nothing is lost by it). Serialized with
  /// the passes.
  Future<void> resetMarks() {
    if (_disposed) return Future.value();
    return _tail = _tail.then((_) async {
      final files = await _library.watchAll().first;
      await _store.resetMarks({for (final f in files) f.id});
    });
  }

  /// Exempts [id] from every automatic deletion, for good, and takes it out of
  /// the warning list.
  Future<void> keep(String id) => _store.updateMarks(
    (m) => AutoDeleteMarks(
      warned: {...m.warned}..remove(id),
      kept: {...m.kept, id},
    ),
  );

  Future<void> _enqueue({required bool deleting, Set<String> left = const {}}) {
    if (_disposed) return Future.value();
    // A failed pass only means nothing was deleted this time: the next one
    // reads everything again.
    return _tail = _tail
        .then((_) => _pass(deleting: deleting, left: left))
        .catchError((Object _) {});
  }

  Future<void> _pass({
    required bool deleting,
    Set<String> left = const {},
  }) async {
    if (left.isNotEmpty) {
      await _store.updateMarks(
        (m) => AutoDeleteMarks(
          warned: {...m.warned}..removeWhere((id, _) => left.contains(id)),
          kept: m.kept,
        ),
      );
      _left.removeAll(left);
    }
    final settings = await _store.readSettings();
    final marks = await _store.readMarks();
    // Marks that cannot be read may hold Keeps: nothing is deleted or written
    // until a clean row exists.
    if (marks.corrupt) return;
    if (!settings.isOn && marks.warned.isEmpty && marks.kept.isEmpty) return;
    final files = await _library.watchAll().first;
    final states = await _states.watchPodcast(localFilesFeedUrl).first;
    final now = _clock().toUtc();
    final review = reviewAutoDelete(
      files: files,
      states: states,
      settings: settings,
      marks: marks,
      now: now,
      loadedId: _loadedId(),
    );
    final addedAt = {for (final f in files) f.id: f.addedAt.toUtc()};
    await _store.updateMarks(
      (m) => AutoDeleteMarks(
        warned: {
          for (final entry in m.warned.entries)
            if (!review.dropWarned.contains(entry.key)) entry.key: entry.value,
          // A new warning replaces a stored mark that proved nothing (from
          // before the file existed, or from the future).
          for (final id in review.newWarned)
            id: _validMark(m.warned[id], addedAt[id], now) ?? now,
        },
        kept: m.kept.difference(review.dropKept),
      ),
    );
    if (!deleting) return;
    final byId = {for (final f in files) f.id: f};
    for (final id in review.delete) {
      try {
        await _deleteIfStillDue(byId[id]!);
      } on Object {
        // This file, its row and its mark stay; the others are still handled
        // and the next pass tries it again.
      }
    }
  }

  static DateTime? _validMark(DateTime? mark, DateTime? added, DateTime now) =>
      mark != null &&
          added != null &&
          !mark.isBefore(added) &&
          !mark.isAfter(now)
      ? mark
      : null;

  Future<void> _deleteIfStillDue(LocalFile reviewed) async {
    final id = reviewed.id;
    final deleted = await _library.deleteIf(id, (current) async {
      // The screen saw it leave the list: its mark is about to go.
      if (_left.contains(id)) return false;
      // Another file under the same id is not the one that was reviewed.
      if (current.id != id ||
          current.addedAt != reviewed.addedAt ||
          current.sizeBytes != reviewed.sizeBytes ||
          current.path != reviewed.path) {
        return false;
      }
      final state = await _states.get(localFilesFeedUrl, id);
      final settings = await _store.readSettings();
      final marks = await _store.readMarks();
      return reviewAutoDelete(
        files: [current],
        states: {id: state},
        settings: settings,
        marks: marks,
        now: _clock(),
        loadedId: _loadedId(),
      ).delete.contains(id);
    }, stillAllowed: () => _loadedId() != id && !_left.contains(id));
    if (!deleted) return;
    await _store.updateMarks(
      (m) => AutoDeleteMarks(
        warned: {...m.warned}..remove(id),
        kept: {...m.kept}..remove(id),
      ),
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    await _playedSub.cancel();
    await _playerSub.cancel();
  }
}
