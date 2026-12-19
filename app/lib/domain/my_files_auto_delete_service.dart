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
}

/// Runs the automatic deletion of My files (I42, S9): the rules are
/// [reviewAutoDelete]; this reads the library, the listening states, the
/// settings and the marks, records which files entered the warning list, and
/// deletes what is due through [delete] (the one delete path of My files:
/// `LocalFileLibrary.delete` with the queue, bookmark and transcript cleanup).
///
/// A pass runs when the app starts and resumes ([run], called by the app), when
/// a file of My files is marked played, and when the player lets go of a file
/// of My files (it could not be deleted while loaded). Passes are serialized
/// and idempotent. Before each deletion the file and its state are read again
/// and the rules are asked once more, so a change since the pass began (marked
/// unplayed, loaded, kept, setting changed) wins.
class MyFilesAutoDelete {
  MyFilesAutoDelete({
    required LocalFileLibrary library,
    required EpisodeStateRepository states,
    required AutoDeleteStore store,
    required EpisodePlayer player,
    required Future<void> Function(String id) delete,
    DateTime Function()? clock,
  }) : _library = library,
       _states = states,
       _store = store,
       _player = player,
       _delete = delete,
       _clock = clock ?? DateTime.now {
    _loaded = _loadedId();
    _playedSub = states.playedEvents.listen((event) {
      if (isLocalFeedUrl(event.feedUrl)) unawaited(run());
    });
    _playerSub = player.states.listen((_) {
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
  final Future<void> Function(String id) _delete;
  final DateTime Function() _clock;
  late final StreamSubscription<EpisodeRef> _playedSub;
  late final StreamSubscription<PlaybackState> _playerSub;
  String? _loaded;
  Future<void> _tail = Future.value();
  var _disposed = false;

  /// The id of the file of My files the player holds (playing or not).
  String? _loadedId() {
    final state = _player.state;
    return isLocalFeedUrl(state.podcast?.feedUrl) ? state.episode?.guid : null;
  }

  /// A pass that records the warnings and deletes what is due. Never throws.
  Future<void> run() => _enqueue(deleting: true);

  /// A pass that only records which files entered the warning list (after a
  /// setting changed, or when the list is shown): deletes nothing.
  Future<void> updateWarnings() => _enqueue(deleting: false);

  /// Exempts [id] from every automatic deletion, for good, and takes it out of
  /// the warning list.
  Future<void> keep(String id) => _store.updateMarks(
    (m) => AutoDeleteMarks(
      warned: {...m.warned}..remove(id),
      kept: {...m.kept, id},
    ),
  );

  Future<void> _enqueue({required bool deleting}) {
    if (_disposed) return Future.value();
    // A failed pass only means nothing was deleted this time: the next one
    // reads everything again.
    return _tail = _tail
        .then((_) => _pass(deleting: deleting))
        .catchError((Object _) {});
  }

  Future<void> _pass({required bool deleting}) async {
    final settings = await _store.readSettings();
    final marks = await _store.readMarks();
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
    await _store.updateMarks(
      (m) => AutoDeleteMarks(
        warned: {
          for (final e in m.warned.entries)
            if (!review.dropWarned.contains(e.key)) e.key: e.value,
          for (final id in review.newWarned) id: m.warned[id] ?? now,
        },
        kept: m.kept.difference(review.dropKept),
      ),
    );
    if (!deleting) return;
    for (final id in review.delete) {
      try {
        await _deleteIfStillDue(id);
      } on Object {
        // This file stays; the others are still handled and the next pass
        // tries it again.
      }
    }
  }

  Future<void> _deleteIfStillDue(String id) async {
    final file = await _library.get(id);
    if (file == null) return;
    final state = await _states.get(localFilesFeedUrl, id);
    final settings = await _store.readSettings();
    final marks = await _store.readMarks();
    final again = reviewAutoDelete(
      files: [file],
      states: {id: state},
      settings: settings,
      marks: marks,
      now: _clock(),
      loadedId: _loadedId(),
    );
    if (!again.delete.contains(id)) return;
    await _delete(id);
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
