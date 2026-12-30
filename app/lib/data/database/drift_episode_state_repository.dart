import 'dart:async';

import 'package:drift/drift.dart';

import '../../domain/continue_listening.dart' show continueListeningLimit;
import '../../domain/episode_state_repository.dart';
import '../../domain/local_files.dart'
    show isLocalFeedUrl, localFilesFeedUrlText;
import '../../domain/podcast_repository.dart';
import 'app_database.dart';
import 'change_watch.dart';
import 'sync_keys.dart';

/// [EpisodeStateRepository] on the device database. Every write stamps
/// `updated_at` (UTC, from [clock] plus the learned server clock offset) and
/// the installation's `device_id`, and records the episode in the sync outbox
/// in the same transaction.
class DriftEpisodeStateRepository implements EpisodeStateRepository {
  DriftEpisodeStateRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  final _played = StreamController<EpisodeRef>.broadcast();

  @override
  Stream<EpisodeRef> get playedEvents => _played.stream;

  String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  @override
  Future<EpisodeState> get(Uri feedUrl, String guid) async {
    final key = _key(feedUrl);
    final row =
        await (_db.select(_db.episodeStates)
              ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
            .getSingleOrNull();
    final archive =
        await (_db.select(_db.episodeArchive)
              ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
            .getSingleOrNull();
    return _state(row, archive?.archived ?? false);
  }

  static EpisodeState _state(EpisodeStateRow? row, bool archived) => row == null
      ? EpisodeState(archived: archived)
      : EpisodeState(
          position: Duration(milliseconds: row.positionMs),
          played: row.played,
          playedAt: row.playedAt?.toUtc(),
          archived: archived,
        );

  @override
  Stream<Map<String, EpisodeState>> watchPodcast(Uri feedUrl) {
    final key = _key(feedUrl);
    Future<Map<String, EpisodeState>> load() async {
      final states = await (_db.select(
        _db.episodeStates,
      )..where((s) => s.feedUrl.equals(key))).get();
      final archived = {
        for (final a in await (_db.select(
          _db.episodeArchive,
        )..where((a) => a.feedUrl.equals(key) & a.archived.equals(true))).get())
          a.guid,
      };
      final byGuid = {for (final s in states) s.guid: s};
      return {
        for (final guid in {...byGuid.keys, ...archived})
          guid: _state(byGuid[guid], archived.contains(guid)),
      };
    }

    // Either table changing re-reads both.
    return _db
        .watchChanges('episode_states_of_podcast_changed', {
          _db.episodeStates,
          _db.episodeArchive,
        })
        .asyncMap((_) => load());
  }

  @override
  Stream<Map<EpisodeRef, EpisodeState>> watchAll() {
    Future<Map<EpisodeRef, EpisodeState>> load() async {
      // Both selects are issued at once: the second must not queue behind a
      // long query another reader starts between them (the full subscriptions
      // read held the connection for seconds on a phone). They are awaited one
      // by one so a failure reaches the stream as the original error and stack
      // (the record `.wait` would wrap it in a ParallelWaitError); if both
      // fail, the states error wins and the archive one is ignored.
      final statesRead = _db.select(_db.episodeStates).get();
      final archivedRead = (_db.select(
        _db.episodeArchive,
      )..where((a) => a.archived.equals(true))).get();
      archivedRead.ignore();
      final states = await statesRead;
      final archived = await archivedRead;
      final byRef = {
        for (final s in states) EpisodeRef(Uri.parse(s.feedUrl), s.guid): s,
      };
      final archivedRefs = {
        for (final a in archived) EpisodeRef(Uri.parse(a.feedUrl), a.guid),
      };
      return {
        for (final ref in {...byRef.keys, ...archivedRefs})
          ref: _state(byRef[ref], archivedRefs.contains(ref)),
      };
    }

    return _db
        .watchChanges('episode_states_all_changed', {
          _db.episodeStates,
          _db.episodeArchive,
        })
        .asyncMap((_) => load());
  }

  /// The stored stamp of the state row of [guid] in [key], null without one.
  Future<DateTime?> _storedStamp(String key, String guid) async =>
      (await (_db.select(_db.episodeStates)
                ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
              .getSingleOrNull())
          ?.updatedAt;

  /// Whether [guid] under [key] is a file of My files that was deleted. Its
  /// state goes with it (`LocalFileLibrary.delete`), and a late write (the
  /// player's last position, a natural end) must not bring it back: a row for
  /// a file that does not exist would stay forever. Checked inside the write's
  /// transaction, which SQLite serializes with the delete's.
  Future<bool> _deletedLocalFile(String key, String guid) async =>
      isLocalFeedUrl(key) &&
      await (_db.select(
            _db.localFiles,
          )..where((f) => f.id.equals(guid))).getSingleOrNull() ==
          null;

  @override
  Future<void> savePosition(Uri feedUrl, String guid, Duration position) async {
    final ms = position.isNegative ? 0 : position.inMilliseconds;
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    await _db.transaction(() async {
      if (await _deletedLocalFile(key, guid)) return;
      final now = await _db.allocateStamp(
        _clock(),
        after: await _storedStamp(key, guid),
      );
      await _db
          .into(_db.episodeStates)
          .insert(
            EpisodeStatesCompanion.insert(
              feedUrl: key,
              guid: guid,
              positionMs: Value(ms),
              updatedAt: now,
              deviceId: deviceId,
            ),
            onConflict: DoUpdate(
              (old) => EpisodeStatesCompanion(
                positionMs: Value(ms),
                updatedAt: Value(now),
                deviceId: Value(deviceId),
              ),
            ),
          );
      await _db.enqueueSync(SyncKind.episodeState, episodeStateKey(key, guid));
    });
  }

  @override
  Future<void> markPlayed(Uri feedUrl, String guid) async {
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    final transition = await _db.transaction(() async {
      if (await _deletedLocalFile(key, guid)) return false;
      final before =
          await (_db.select(_db.episodeStates)
                ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
              .getSingleOrNull();
      final (stamp: now, time: playedAt) = await _db.allocateStampAt(
        _clock(),
        after: before?.updatedAt,
      );
      await _db
          .into(_db.episodeStates)
          .insertOnConflictUpdate(
            EpisodeStatesCompanion.insert(
              feedUrl: key,
              guid: guid,
              positionMs: const Value(0),
              played: const Value(true),
              // A file of My files is never synced and its auto-deletion
              // counts real time: the raw device clock, with no learned sync
              // offset and no stamp counter (S9).
              playedAt: Value(
                isLocalFeedUrl(key) ? _clock().toUtc() : playedAt,
              ),
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.episodeState, episodeStateKey(key, guid));
      return before?.played != true;
    });
    // After the commit, and only for a real change to played.
    if (transition) _played.add(EpisodeRef(feedUrl, guid));
  }

  @override
  Future<void> markUnplayed(Uri feedUrl, String guid) async {
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    await _db.transaction(() async {
      if (await _deletedLocalFile(key, guid)) return;
      final now = await _db.allocateStamp(
        _clock(),
        after: await _storedStamp(key, guid),
      );
      await _db
          .into(_db.episodeStates)
          .insertOnConflictUpdate(
            EpisodeStatesCompanion.insert(
              feedUrl: key,
              guid: guid,
              positionMs: const Value(0),
              played: const Value(false),
              playedAt: const Value(null),
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.episodeState, episodeStateKey(key, guid));
    });
  }

  /// Episodes written per transaction by the `...Many` methods.
  static const _batchSize = 500;

  @override
  Future<void> markPlayedMany(
    Uri feedUrl,
    Iterable<String> guids, {
    bool onlyUntouched = false,
  }) => _writeMany(feedUrl, guids, played: true, onlyUntouched: onlyUntouched);

  @override
  Future<void> markUnplayedMany(Uri feedUrl, Iterable<String> guids) =>
      _writeMany(feedUrl, guids, played: false);

  Future<void> _writeMany(
    Uri feedUrl,
    Iterable<String> guids, {
    required bool played,
    bool onlyUntouched = false,
  }) async {
    final unique = guids.toSet().toList();
    if (unique.isEmpty) return;
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    for (var i = 0; i < unique.length; i += _batchSize) {
      final chunk = unique.sublist(
        i,
        i + _batchSize < unique.length ? i + _batchSize : unique.length,
      );
      final transitions = await _db.transaction(() async {
        final stored = await (_db.select(
          _db.episodeStates,
        )..where((s) => s.feedUrl.equals(key) & s.guid.isIn(chunk))).get();
        final stamps = {for (final s in stored) s.guid: s.updatedAt};
        final already = {
          for (final s in stored)
            if (onlyUntouched
                ? (s.played || s.positionMs > 0 || s.playedAt != null)
                : s.played)
              s.guid,
        };
        final changed = <String>[];
        for (final guid in chunk) {
          if (played && already.contains(guid)) continue;
          final (stamp: now, time: playedAt) = await _db.allocateStampAt(
            _clock(),
            after: stamps[guid],
          );
          await _db
              .into(_db.episodeStates)
              .insertOnConflictUpdate(
                EpisodeStatesCompanion.insert(
                  feedUrl: key,
                  guid: guid,
                  positionMs: const Value(0),
                  played: Value(played),
                  playedAt: Value(played ? playedAt : null),
                  updatedAt: now,
                  deviceId: deviceId,
                ),
              );
          await _db.enqueueSync(
            SyncKind.episodeState,
            episodeStateKey(key, guid),
          );
          if (played) changed.add(guid);
        }
        return changed;
      });
      for (final guid in transitions) {
        _played.add(EpisodeRef(feedUrl, guid));
      }
    }
  }

  @override
  Future<void> restoreState(
    Uri feedUrl,
    String guid,
    EpisodeState previous, {
    bool onlyIfAbsent = false,
  }) async {
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    await _db.transaction(() async {
      final stored = await _storedStamp(key, guid);
      if (onlyIfAbsent && stored != null) return;
      final now = await _db.allocateStamp(_clock(), after: stored);
      await _db
          .into(_db.episodeStates)
          .insertOnConflictUpdate(
            EpisodeStatesCompanion.insert(
              feedUrl: key,
              guid: guid,
              positionMs: Value(previous.position.inMilliseconds),
              played: Value(previous.played),
              playedAt: Value(previous.playedAt),
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(SyncKind.episodeState, episodeStateKey(key, guid));
    });
  }

  @override
  Future<void> archive(Uri feedUrl, String guid) =>
      _setArchived(feedUrl, guid, true);

  @override
  Future<void> unarchive(Uri feedUrl, String guid) =>
      _setArchived(feedUrl, guid, false);

  /// Writes only the archive row: the episode state (position, played) is
  /// never read or written here, so archiving cannot overwrite progress that
  /// another device synced, and playing never touches archived.
  Future<void> _setArchived(Uri feedUrl, String guid, bool archived) async {
    final deviceId = await _db.deviceId();
    final key = _key(feedUrl);
    await _db.transaction(() async {
      final before =
          await (_db.select(_db.episodeArchive)
                ..where((s) => s.feedUrl.equals(key) & s.guid.equals(guid)))
              .getSingleOrNull();
      if ((before?.archived ?? false) == archived) return;
      final now = await _db.allocateStamp(_clock(), after: before?.updatedAt);
      await _db
          .into(_db.episodeArchive)
          .insertOnConflictUpdate(
            EpisodeArchiveCompanion.insert(
              feedUrl: key,
              guid: guid,
              archived: Value(archived),
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      await _db.enqueueSync(
        SyncKind.episodeArchive,
        episodeStateKey(key, guid),
      );
    });
  }

  /// Started episodes of subscribed podcasts that still have the episode
  /// stored, and started files of My files that are still stored: exactly
  /// what the library's row can show (see `continueListening`), so the filter
  /// and the LIMIT run in SQL and the stream never carries more than
  /// [continueListeningLimit] rows.
  @override
  Stream<List<StartedEpisode>> watchStarted() {
    final s = _db.episodeStates;
    final a = _db.episodeArchive;
    final p = _db.podcasts;
    final e = _db.episodes;
    final f = _db.localFiles;
    final query =
        _db.select(s).join([
            leftOuterJoin(
              a,
              a.feedUrl.equalsExp(s.feedUrl) & a.guid.equalsExp(s.guid),
            ),
            leftOuterJoin(
              p,
              p.feedUrl.equalsExp(s.feedUrl) & p.removed.equals(false),
            ),
            leftOuterJoin(
              e,
              e.feedUrl.equalsExp(s.feedUrl) & e.guid.equalsExp(s.guid),
            ),
            leftOuterJoin(
              f,
              s.feedUrl.equals(localFilesFeedUrlText) & f.id.equalsExp(s.guid),
            ),
          ])
          ..where(
            s.positionMs.isBiggerThanValue(0) &
                s.played.equals(false) &
                (a.archived.isNull() | a.archived.equals(false)) &
                ((p.feedUrl.isNotNull() & e.guid.isNotNull()) |
                    f.id.isNotNull()),
          )
          ..orderBy([
            OrderingTerm.desc(s.updatedAt),
            OrderingTerm.asc(s.feedUrl),
            OrderingTerm.asc(s.guid),
          ])
          ..limit(continueListeningLimit);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          StartedEpisode(
            EpisodeRef(Uri.parse(r.read(s.feedUrl)!), r.read(s.guid)!),
            Duration(milliseconds: r.read(s.positionMs)!),
          ),
      ],
    );
  }
}
